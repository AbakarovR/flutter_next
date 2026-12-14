import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:path_provider/path_provider.dart';

/// Единое место, где лежат резервные копии на диске.
/// Папка данных приложения не попадает в «Документы» и облачную
/// синхронизацию вроде OneDrive, а в копиях есть персональные данные.
class BackupStorage {
  static const keepDaily = 14;
  static const keepPreRestore = 5;

  static Future<Directory?> directory() async {
    if (kIsWeb) return null;
    final base = await getApplicationSupportDirectory();
    final dir = Directory('${base.path}${Platform.pathSeparator}backups');
    await dir.create(recursive: true);
    return dir;
  }

  static Future<bool> exists(String name) async {
    final dir = await directory();
    if (dir == null) return false;
    return File('${dir.path}${Platform.pathSeparator}$name').exists();
  }

  /// Пишет через временный файл: сбой не оставит битую копию.
  static Future<File?> write(String name, String data) async {
    final dir = await directory();
    if (dir == null) return null;
    final file = File('${dir.path}${Platform.pathSeparator}$name');
    final tmp = File('${file.path}.tmp');
    await tmp.writeAsString(data, flush: true);
    await tmp.rename(file.path);
    return file;
  }

  /// Оставляет [keep] самых новых файлов с таким началом имени.
  /// В имени дата, поэтому порядок по имени совпадает с хронологическим.
  static Future<void> prune(String prefix, int keep) async {
    final dir = await directory();
    if (dir == null) return;
    final files = await dir
        .list()
        .where(
          (e) =>
              e is File &&
              e.uri.pathSegments.last.startsWith(prefix) &&
              e.path.endsWith('.json'),
        )
        .cast<File>()
        .toList();
    files.sort((a, b) => b.path.compareTo(a.path));
    for (final old in files.skip(keep)) {
      await old.delete();
    }
  }

  static String stamp(DateTime d) =>
      d.toIso8601String().replaceAll(':', '-').split('.').first;

  /// Снимок данных перед восстановлением. Если записать его не удалось,
  /// исключение остановит восстановление: терять данные без страховки нельзя.
  static Future<void> saveSnapshot(String json) async {
    await write('pre-restore-${stamp(DateTime.now())}.json', json);
    await prune('pre-restore-', keepPreRestore);
  }

  static const _lastExportFile = 'last_export.txt';

  /// Запоминает, когда пользователь последний раз сохранил копию наружу.
  static Future<void> markExported() async {
    final dir = await directory();
    if (dir == null) return;
    await File(
      '${dir.path}${Platform.pathSeparator}$_lastExportFile',
    ).writeAsString(DateTime.now().toIso8601String(), flush: true);
  }

  static Future<DateTime?> lastExport() async {
    final dir = await directory();
    if (dir == null) return null;
    final file = File('${dir.path}${Platform.pathSeparator}$_lastExportFile');
    if (!await file.exists()) return null;
    return DateTime.tryParse((await file.readAsString()).trim());
  }

  /// Переносит копии старой версии из Документов/OilPro/backups.
  static Future<void> migrateLegacy() async {
    if (kIsWeb) return;
    try {
      final docs = await getApplicationDocumentsDirectory();
      final sep = Platform.pathSeparator;
      final old = Directory('${docs.path}${sep}OilPro${sep}backups');
      if (!await old.exists()) return;
      final target = await directory();
      if (target == null) return;

      final entries = await old.list().toList();
      for (final e in entries) {
        if (e is! File) continue;
        final name = e.uri.pathSegments.last;
        if (!name.startsWith('oilpro-') || !name.endsWith('.json')) continue;
        final dest = File('${target.path}$sep$name');
        if (!await dest.exists()) await e.copy(dest.path);
        await e.delete();
      }
      // Пустые папки убираем, чужие файлы не трогаем.
      if (await old.list().isEmpty) await old.delete();
      final parent = old.parent;
      if (await parent.list().isEmpty) await parent.delete();
    } catch (e) {
      debugPrint('Перенос старых копий не удался: $e');
    }
  }
}
