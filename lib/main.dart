import 'dart:async';

import 'package:cupertino_ui/cupertino_ui.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart' show DeviceOrientation, SystemChrome;
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'features/sync/providers.dart';
import 'app/app.dart';
import 'core/utils/error_log.dart';
import 'features/backup/data/auto_backup.dart';
import 'features/backup/providers.dart';

Future<void> main() async {
  WidgetsFlutterBinding.ensureInitialized();

  // На телефоне интерфейс рассчитан на портрет. Десктоп не трогаем.
  if (defaultTargetPlatform == TargetPlatform.android) {
    await SystemChrome.setPreferredOrientations(const [
      DeviceOrientation.portraitUp,
    ]);
  }

  // Ошибки отрисовки и ошибки в асинхронном коде попадают в журнал,
  // а не пропадают молча.
  FlutterError.onError = (details) {
    FlutterError.presentError(details);
    unawaited(ErrorLog.write(details.exception, details.stack));
  };
  PlatformDispatcher.instance.onError = (error, stack) {
    unawaited(ErrorLog.write(error, stack));
    return true; // обработано, приложение не завершается
  };

  // Контейнер создаём вручную, чтобы запустить автокопию вне экранов.
  final container = ProviderContainer();

  // Автосинхронизация: сама ничего не делает, пока устройство не подключено
  // к мастерской.
  container.read(syncSchedulerProvider);

  // Первая проверка через 5 секунд, дальше раз в час. Копия пишется раз в сутки.
  final autoBackup = AutoBackup(container.read(backupServiceProvider));
  Timer(const Duration(seconds: 5), autoBackup.runIfDue);
  Timer.periodic(const Duration(hours: 1), (_) => autoBackup.runIfDue());

  runApp(
    UncontrolledProviderScope(container: container, child: const OilProApp()),
  );
}
