import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:path_provider/path_provider.dart';

/// Пишет необработанные ошибки в файл рядом с данными приложения,
/// чтобы сбой у клиента можно было разобрать, а не гадать.
class ErrorLog {
  static const _maxBytes = 512 * 1024;

  static Future<void> write(Object error, StackTrace? stack) async {
    debugPrint('Ошибка: $error\n$stack');
    if (kIsWeb) return;
    try {
      final dir = await getApplicationSupportDirectory();
      final file = File(
        '${dir.path}${Platform.pathSeparator}oilpro-errors.log',
      );
      // Простая ротация: файл не растёт бесконечно.
      if (await file.exists() && await file.length() > _maxBytes) {
        await file.writeAsString('');
      }
      await file.writeAsString(
        '${DateTime.now().toIso8601String()} $error\n$stack\n\n',
        mode: FileMode.append,
        flush: true,
      );
    } catch (_) {
      // Журнал не должен сам ронять приложение.
    }
  }
}
