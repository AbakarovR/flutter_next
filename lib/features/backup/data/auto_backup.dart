import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:path_provider/path_provider.dart';

import 'backup_service.dart';

/// Раз в сутки сохраняет резервную копию в Документы/OilPro/backups
/// и хранит последние [keep] копий.
class AutoBackup {
  AutoBackup(this.service);

  final BackupService service;

  static const keep = 14;

  Future<void> runIfDue() async {
    if (kIsWeb) return;
    try {
      final docs = await getApplicationDocumentsDirectory();
      final sep = Platform.pathSeparator;
      final dir = Directory('${docs.path}${sep}OilPro${sep}backups');
      await dir.create(recursive: true);

      final file = File('${dir.path}${sep}oilpro-${_day(DateTime.now())}.json');
      if (await file.exists()) return; // за сегодня копия уже есть

      final data = await service.createBackup();
      // Сначала во временный файл: сбой не оставит битую копию.
      final tmp = File('${file.path}.tmp');
      await tmp.writeAsString(data, flush: true);
      await tmp.rename(file.path);

      await _prune(dir);
    } catch (e) {
      debugPrint('Автокопия не удалась: $e');
    }
  }

  /// Удаляет самые старые копии. Чужие файлы в папке не трогаем.
  Future<void> _prune(Directory dir) async {
    final files = await dir
        .list()
        .where(
          (e) =>
              e is File &&
              e.uri.pathSegments.last.startsWith('oilpro-') &&
              e.path.endsWith('.json'),
        )
        .cast<File>()
        .toList();
    // В имени дата, поэтому порядок по имени совпадает с хронологическим.
    files.sort((a, b) => b.path.compareTo(a.path));
    for (final old in files.skip(keep)) {
      await old.delete();
    }
  }

  static String _day(DateTime d) =>
      '${d.year}-${d.month.toString().padLeft(2, '0')}-'
      '${d.day.toString().padLeft(2, '0')}';
}
