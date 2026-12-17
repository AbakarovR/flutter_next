import 'package:flutter/foundation.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../core/database/database_provider.dart';
import 'data/backup_service.dart';
import 'data/backup_storage.dart';

final backupServiceProvider = Provider<BackupService>(
  (ref) => BackupService(ref.watch(databaseProvider)),
);

/// Сколько дней прошло с последней копии вне устройства.
/// null: копию ни разу не выгружали. На вебе файлов нет, напоминание
/// там не нужно, поэтому возвращаем 0.
final backupAgeDaysProvider = FutureProvider.autoDispose<int?>((ref) async {
  if (kIsWeb) return 0;
  final last = await BackupStorage.lastExport();
  if (last == null) return null;
  return DateTime.now().difference(last).inDays;
});
