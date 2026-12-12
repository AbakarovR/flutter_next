/// Ошибка, текст которой можно показать пользователю как есть.
abstract interface class UserFacingException implements Exception {}

/// Превращает любое исключение в текст для человека.
String userMessage(Object error) {
  if (error is UserFacingException) return error.toString();
  if (error is ArgumentError) {
    return error.message?.toString() ?? 'Проверьте введённые данные.';
  }
  return 'Операция не выполнена. Подробности записаны в журнал ошибок.';
}
