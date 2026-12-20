import 'dart:convert';

import 'package:cupertino_ui/cupertino_ui.dart';
import 'package:file_selector/file_selector.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:share_plus/share_plus.dart';
import '../../../core/utils/error_log.dart';
import '../../../core/widgets/ui_kit.dart';
import '../data/backup_crypto.dart';
import '../data/backup_service.dart';
import '../data/backup_storage.dart';
import '../providers.dart';
import 'password_dialog.dart';
import '../../../core/database/database_provider.dart';
import '../../sync/data/sync_service.dart';

class BackupPage extends ConsumerStatefulWidget {
  const BackupPage({super.key});

  @override
  ConsumerState<BackupPage> createState() => _BackupPageState();
}

class _BackupPageState extends ConsumerState<BackupPage> {
  bool _busy = false;
  String? _message;
  bool _messageIsError = false;
  DateTime? _lastExport;
  String? _autoDir;
  bool _infoLoaded = false;

  @override
  void initState() {
    super.initState();
    _loadInfo();
  }

  Future<void> _loadInfo() async {
    final last = await BackupStorage.lastExport();
    final dir = await BackupStorage.directory();
    if (!mounted) return;
    setState(() {
      _lastExport = last;
      _autoDir = dir?.path;
      _infoLoaded = true;
    });
  }

  void _showMessage(String message, {bool error = false}) {
    if (!mounted) return;
    setState(() {
      _message = message;
      _messageIsError = error;
    });
  }

  Future<void> _export(
    BuildContext actionContext, {
    required bool encrypted,
  }) async {
    final box = actionContext.findRenderObject() as RenderBox?;
    final sharePositionOrigin = box == null
        ? null
        : box.localToGlobal(Offset.zero) & box.size;

    String? password;
    if (encrypted) {
      password = await askPassword(context, confirmNew: true);
      if (password == null || !mounted) return;
    }

    setState(() => _busy = true);
    try {
      var data = await ref.read(backupServiceProvider).createBackup();
      if (password != null) data = await BackupCrypto.encrypt(data, password);

      final stamp = DateTime.now()
          .toIso8601String()
          .replaceAll(':', '-')
          .split('.')
          .first;
      final name = 'oilpro-backup-$stamp${encrypted ? '-protected' : ''}.json';
      final file = XFile.fromData(
        utf8.encode(data),
        mimeType: 'application/json',
        name: name,
      );

      final mobile =
          defaultTargetPlatform == TargetPlatform.android ||
          defaultTargetPlatform == TargetPlatform.iOS;
      if (kIsWeb || mobile) {
        await SharePlus.instance.share(
          ShareParams(
            files: [file],
            title: 'Резервная копия OilPro',
            sharePositionOrigin: sharePositionOrigin,
          ),
        );
        _showMessage(
          'Резервная копия подготовлена для сохранения или отправки.',
        );
      } else {
        final location = await getSaveLocation(
          suggestedName: name,
          confirmButtonText: 'Сохранить',
          acceptedTypeGroups: [
            const XTypeGroup(
              label: 'Резервная копия OilPro',
              extensions: ['json'],
              mimeTypes: ['application/json'],
              uniformTypeIdentifiers: ['public.json'],
            ),
          ],
        );
        if (location == null) return;
        await file.saveTo(location.path);
        _showMessage('Резервная копия сохранена.');
      }
      await BackupStorage.markExported();
      ref.invalidate(backupAgeDaysProvider);
      await _loadInfo();
    } catch (error) {
      _showMessage('Не удалось создать копию: $error', error: true);
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _shareLog() async {
    try {
      final log = await ErrorLog.file();
      if (log == null || !await log.exists() || await log.length() == 0) {
        _showMessage('Журнал ошибок пуст: сбоев не было.');
        return;
      }
      final file = XFile(
        log.path,
        mimeType: 'text/plain',
        name: 'oilpro-errors.log',
      );
      final mobile =
          defaultTargetPlatform == TargetPlatform.android ||
          defaultTargetPlatform == TargetPlatform.iOS;
      if (kIsWeb || mobile) {
        await SharePlus.instance.share(
          ShareParams(files: [file], title: 'Журнал ошибок OilPro'),
        );
      } else {
        final location = await getSaveLocation(
          suggestedName: 'oilpro-errors.log',
          confirmButtonText: 'Сохранить',
        );
        if (location == null) return;
        await file.saveTo(location.path);
        _showMessage('Журнал сохранён.');
      }
    } catch (error) {
      _showMessage('Не удалось отправить журнал: $error', error: true);
    }
  }

  Future<void> _import() async {
    final XFile? file;
    try {
      file = await openFile();
    } catch (error) {
      _showMessage('Не удалось открыть выбор файла: $error', error: true);
      return;
    }
    if (file == null || !mounted) return;

    String contents;
    try {
      contents = await file.readAsString();
    } catch (error) {
      _showMessage('Не удалось прочитать файл: $error', error: true);
      return;
    }

    if (!mounted) return;
    if (BackupCrypto.isEncrypted(contents)) {
      final password = await askPassword(context, confirmNew: false);
      if (password == null || !mounted) return;
      setState(() => _busy = true);
      try {
        contents = await BackupCrypto.decrypt(contents, password);
      } on BackupFormatException catch (error) {
        _showMessage(error.message, error: true);
        return;
      } finally {
        if (mounted) setState(() => _busy = false);
      }
    }

    final BackupSummary summary;
    try {
      summary = ref.read(backupServiceProvider).inspectBackup(contents);
    } on BackupFormatException catch (error) {
      _showMessage(error.message, error: true);
      return;
    }
    if (!mounted) return;

    final synced =
        await SyncService.boundWorkspace(ref.read(databaseProvider)) != null;
    if (!mounted) return;

    final confirmed = await confirm(
      context,
      'Заменить текущие данные?',
      'Из файла будут восстановлены клиенты: ${summary.clients}, '
          'автомобили: ${summary.vehicles}, товары: ${summary.products}, '
          'заказы: ${summary.orders}. Текущая база будет заменена. '
          'Перед заменой приложение само сохранит снимок текущих данных.'
          '${synced ? '\n\nУстройство подключено к облаку: после '
                    'восстановления данные сольются с облаком, побеждает более '
                    'новая версия каждой записи. Облако к состоянию копии не '
                    'откатится.' : ''}',
      action: 'Восстановить',
      destructive: true,
    );
    if (!confirmed || !mounted) return;

    setState(() => _busy = true);
    try {
      await ref.read(backupServiceProvider).restoreBackup(contents);
      _showMessage('Данные восстановлены из резервной копии.');
    } on BackupFormatException catch (error) {
      _showMessage(error.message, error: true);
    } catch (error) {
      _showMessage('Не удалось восстановить данные: $error', error: true);
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _undo() async {
    final confirmed = await confirm(
      context,
      'Отменить восстановление?',
      'Вернутся данные, которые были до восстановления. '
          'Текущие данные будут заменены.',
      action: 'Вернуть',
      destructive: true,
    );
    if (!confirmed || !mounted) return;

    setState(() => _busy = true);
    try {
      await ref.read(backupServiceProvider).undoRestore();
      _showMessage('Данные возвращены.');
    } catch (error) {
      _showMessage('Не удалось вернуть данные: $error', error: true);
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  /// Напоминание о копии вне устройства. Автокопии лежат на этом же
  /// устройстве и не спасут при его потере или поломке.
  Widget _exportStatus() {
    if (!_infoLoaded) return const SizedBox.shrink();
    final last = _lastExport;
    final days = last == null ? null : DateTime.now().difference(last).inDays;
    final stale = days == null || days >= 7;
    final text = last == null
        ? 'Копия вне этого устройства ещё не создавалась. Если устройство '
              'потеряется или сломается, данные вернуть будет нечем.'
        : days == 0
        ? 'Последняя копия вне устройства: сегодня.'
        : 'Последняя копия вне устройства: $days дн. назад.';
    return Padding(
      padding: const EdgeInsets.fromLTRB(24, 8, 24, 8),
      child: Text(
        text,
        textAlign: TextAlign.center,
        style: TextStyle(
          fontSize: 13,
          fontWeight: stale ? FontWeight.w600 : FontWeight.w400,
          color: stale
              ? CupertinoColors.systemOrange
              : CupertinoColors.systemGreen,
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) => AppPage(
    title: 'Резервная копия',
    children: [
      const Hint(
        'Копия содержит данные клиентов, автомобилей, заказов, склада и '
        'отчётов. Для хранения в облаке или отправки используйте копию с '
        'паролем.',
      ),
      _exportStatus(),
      LiquidSection(
        header: const Text('Данные приложения'),
        children: [
          CupertinoListTile(
            leading: const Icon(CupertinoIcons.lock_shield),
            title: const Text('Копия с паролем'),
            subtitle: const Text(
              'Зашифрованный файл, безопасно хранить в облаке',
            ),
            trailing: const CupertinoListTileChevron(),
            onTap: _busy ? null : () => _export(context, encrypted: true),
          ),
          CupertinoListTile(
            leading: const Icon(CupertinoIcons.square_arrow_up),
            title: const Text('Копия без пароля'),
            subtitle: const Text('Открытый файл: храните только у себя'),
            trailing: const CupertinoListTileChevron(),
            onTap: _busy ? null : () => _export(context, encrypted: false),
          ),
          CupertinoListTile(
            leading: const Icon(CupertinoIcons.square_arrow_down),
            title: const Text('Восстановить из файла'),
            subtitle: const Text('Заменит данные в этом приложении'),
            trailing: const CupertinoListTileChevron(),
            onTap: _busy ? null : _import,
          ),
          if (ref.read(backupServiceProvider).canUndoRestore)
            CupertinoListTile(
              leading: const Icon(CupertinoIcons.arrow_uturn_left),
              title: const Text('Отменить восстановление'),
              subtitle: const Text('Вернуть данные, которые были до него'),
              trailing: const CupertinoListTileChevron(),
              onTap: _busy ? null : _undo,
            ),
        ],
      ),
      LiquidSection(
        header: const Text('Диагностика'),
        children: [
          CupertinoListTile(
            leading: const Icon(CupertinoIcons.ant),
            title: const Text('Отправить журнал ошибок'),
            subtitle: const Text('Если приложение вело себя странно'),
            trailing: const CupertinoListTileChevron(),
            onTap: _busy ? null : _shareLog,
          ),
        ],
      ),
      if (_autoDir != null)
        Hint(
          'Автоматические копии (раз в сутки, последние 14) лежат на этом '
          'устройстве: $_autoDir',
        ),
      if (_busy) const Loading(),
      if (_message != null)
        Padding(
          padding: const EdgeInsets.symmetric(horizontal: 24),
          child: Text(
            _message!,
            textAlign: TextAlign.center,
            style: TextStyle(
              fontSize: 13,
              color: _messageIsError
                  ? CupertinoColors.systemRed
                  : CupertinoColors.systemGrey,
            ),
          ),
        ),
    ],
  );
}
