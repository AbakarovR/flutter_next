import 'package:cupertino_ui/cupertino_ui.dart';

import '../utils/error_log.dart';
import '../utils/user_error.dart';
import 'ui_kit.dart';

/// Выполняет действие и при ошибке показывает понятное окно,
/// а неожиданные ошибки пишет в журнал. Возвращает true при успехе.
Future<bool> runSafely(
  BuildContext context,
  Future<void> Function() action, {
  String title = 'Не удалось выполнить',
}) async {
  try {
    await action();
    return true;
  } catch (error, stack) {
    if (error is! UserFacingException && error is! ArgumentError) {
      await ErrorLog.write(error, stack);
    }
    if (context.mounted) await notice(context, title, userMessage(error));
    return false;
  }
}
