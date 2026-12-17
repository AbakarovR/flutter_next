import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:path_provider/path_provider.dart';

/// Пишет необработанные ошибки в файл рядом с данными приложения,
/// чтобы сбой у клиента можно было разобрать, а не гадать.
class ErrorLog {
  static const _maxBytes = 512 * 1024;

  /// Файл журнала. На вебе файлов нет, поэтому null.
  static Future<File?> file() async {
    if (kIsWeb) return null;
    final dir = await getApplicationSupportDirectory();
    return File('${dir.path}${Platform.pathSeparator}oilpro-errors.log');
  }

  static Future<void> write(Object error, StackTrace? stack) async {
    debugPrint('Ошибка: $error\n$stack');
    if (kIsWeb) return;
    try {
      final log = await file();
      if (log == null) return;
      // Простая ротация: файл не растёт бесконечно.
      if (await log.exists() && await log.length() > _maxBytes) {
        await log.writeAsString('');
      }
      await log.writeAsString(
        '${DateTime.now().toIso8601String()} $error\n$stack\n\n',
        mode: FileMode.append,
        flush: true,
      );
    } catch (_) {
      // Журнал не должен сам ронять приложение.
    }
  }
}
