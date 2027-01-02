import 'dart:io';

import 'package:path_provider/path_provider.dart';

import '../utils/error_log.dart';

/// Где лежит файл базы и как его защитить при обновлении схемы.
class DatabaseFiles {
  DatabaseFiles._();

  static const fileName = 'oilpro.sqlite';
  static const _keepPreMigration = 3;

  /// Путь к файлу базы. На Windows база живёт в папке данных приложения,
  /// а не в «Документах»: ту часто синхронизирует OneDrive, и работающий
  /// файл SQLite в облаке может повредиться. На телефоне путь не меняется.
  static Future<String> resolvePath(int schemaVersion) async {
    final sep = Platform.pathSeparator;
    final documents = await getApplicationDocumentsDirectory();
    final support = await getApplicationSupportDirectory();
    var path = '${documents.path}$sep$fileName';

    if (Platform.isWindows) {
      final target = '${support.path}$sep$fileName';
      try {
        await moveLegacyIfNeeded(legacy: path, target: target);
        path = target;
      } catch (error, stack) {
        // Не получилось перенести: работаем со старым файлом, данные целы.
        await ErrorLog.write(error, stack);
      }
    }

    await snapshotBeforeMigration(
      path,
      schemaVersion,
      backupsDir: '${support.path}${sep}backups',
    );
    return path;
  }

  /// Переносит базу из [legacy] в [target], если в новом месте её ещё нет.
  /// Старый файл не удаляется: он получает суффикс «.moved» как страховка.
  static Future<void> moveLegacyIfNeeded({
    required String legacy,
    required String target,
  }) async {
    final old = File(legacy);
    final next = File(target);
    if (await next.exists() || !await old.exists()) return;

    await next.parent.create(recursive: true);

    // Если приложение упало посреди записи, остался «горячий» журнал SQLite:
    // он должен переехать вместе с базой.
    final journal = File('$legacy-journal');
    if (await journal.exists()) await journal.copy('$target-journal');

    // Через временный файл: сбой не оставит в новом месте половину базы.
    final tmp = File('$target.tmp');
    await old.copy(tmp.path);
    if (await tmp.length() != await old.length()) {
      await tmp.delete();
      throw FileSystemException('База скопирована не полностью', legacy);
    }
    await tmp.rename(target);
    await old.rename('$legacy.moved');
  }

  /// Если версия схемы в файле ниже текущей, при открытии пройдёт миграция.
  /// Перед ней сохраняем копию файла: сбой миграции не должен убить данные.
  static Future<void> snapshotBeforeMigration(
    String path,
    int schemaVersion, {
    required String backupsDir,
  }) async {
    try {
      final file = File(path);
      if (!await file.exists()) return; // база новая
      final stored = await _storedVersion(file);
      if (stored == null || stored == 0 || stored >= schemaVersion) return;

      final dir = Directory(backupsDir);
      await dir.create(recursive: true);
      final name = 'pre-migration-v$stored-${_stamp(DateTime.now())}.sqlite';
      final copy = '${dir.path}${Platform.pathSeparator}$name';
      await file.copy(copy);
      final journal = File('$path-journal');
      if (await journal.exists()) await journal.copy('$copy-journal');
      await _prune(dir);
    } catch (error, stack) {
      await ErrorLog.write(error, stack);
    }
  }

  /// user_version из заголовка файла SQLite (смещение 60, 4 байта).
  /// Читаем напрямую, не открывая базу и не запуская миграцию.
  static Future<int?> _storedVersion(File file) async {
    final raf = await file.open();
    try {
      final header = await raf.read(100);
      if (header.length < 64) return null;
      if (String.fromCharCodes(header.sublist(0, 15)) != 'SQLite format 3') {
        return null;
      }
      return (header[60] << 24) |
          (header[61] << 16) |
          (header[62] << 8) |
          header[63];
    } finally {
      await raf.close();
    }
  }

  static Future<void> _prune(Directory dir) async {
    final files = await dir
        .list()
        .where(
          (e) =>
              e is File &&
              e.uri.pathSegments.last.startsWith('pre-migration-') &&
              e.path.endsWith('.sqlite'),
        )
        .cast<File>()
        .toList();
    // Сортируем по дате в имени. Сравнивать имена целиком нельзя: как строка
    // «v10» меньше «v9», и самая свежая копия удалялась бы первой.
    files.sort((a, b) => _stampIn(b).compareTo(_stampIn(a)));
    for (final old in files.skip(_keepPreMigration)) {
      await old.delete();
      final journal = File('${old.path}-journal');
      if (await journal.exists()) await journal.delete();
    }
  }

  static final _stampPattern = RegExp(r'\d{4}-\d{2}-\d{2}T\d{2}-\d{2}-\d{2}');

  static String _stampIn(File file) =>
      _stampPattern.firstMatch(file.uri.pathSegments.last)?.group(0) ?? '';

  static String _stamp(DateTime d) =>
      d.toIso8601String().replaceAll(':', '-').split('.').first;
}
