import 'dart:async';

import 'package:cupertino_ui/cupertino_ui.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import 'app/app.dart';
import 'features/backup/data/auto_backup.dart';
import 'features/backup/providers.dart';

void main() {
  WidgetsFlutterBinding.ensureInitialized();

  // Контейнер создаём вручную, чтобы запустить автокопию вне экранов.
  final container = ProviderContainer();

  // Через несколько секунд после запуска, чтобы не мешать первому кадру.
  unawaited(
    Future<void>.delayed(
      const Duration(seconds: 5),
      () => AutoBackup(container.read(backupServiceProvider)).runIfDue(),
    ),
  );

  runApp(
    UncontrolledProviderScope(container: container, child: const OilProApp()),
  );
}
