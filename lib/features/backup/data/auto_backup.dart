import 'package:flutter/foundation.dart';

import '../../../core/utils/error_log.dart';
import 'backup_service.dart';
import 'backup_storage.dart';

/// Раз в сутки сохраняет резервную копию в папку данных приложения
/// и хранит последние [keep] копий.
class AutoBackup {
  AutoBackup(this.service);

  final BackupService service;

  static const keep = BackupStorage.keepDaily;

  Future<void> runIfDue() async {
    if (kIsWeb) return;
    try {
      await BackupStorage.migrateLegacy();

      final name = 'oilpro-${_day(DateTime.now())}.json';
      if (await BackupStorage.exists(name)) return; // за сегодня копия есть

      await BackupStorage.write(name, await service.createBackup());
      await BackupStorage.prune('oilpro-', keep);
    } catch (e, s) {
      await ErrorLog.write(e, s);
    }
  }

  static String _day(DateTime d) =>
      '${d.year}-${d.month.toString().padLeft(2, '0')}-'
      '${d.day.toString().padLeft(2, '0')}';
}
