import 'package:intl/intl.dart';

final _fmt = NumberFormat.currency(locale: 'ru', symbol: '₽', decimalDigits: 2);
final _plain = NumberFormat.decimalPattern('ru');

/// 150050 → «1 500,50 ₽». Только для показа, считаем всегда в копейках.
String formatMoney(int kopecks) => _fmt.format(kopecks / 100);

/// 1250000 → «12 500 ₽». Короткая запись для карточек.
String formatRub(int kopecks) => '${_plain.format((kopecks / 100).round())} ₽';

/// «1500,50» (ввод) → 150050.
int parseMoney(String input) => _parseScaled(input, 2);

/// Проверяет ввод до сохранения, чтобы ошибочная строка не превращалась в 0.
bool isMoneyInputValid(String input, {bool allowEmpty = false}) =>
    _isScaledInputValid(input, allowEmpty: allowEmpty);

/// 4500 → «4,5».
String formatQty(int milli) {
  final v = milli / 1000;
  return v == v.roundToDouble()
      ? v.toInt().toString()
      : v.toString().replaceAll('.', ',');
}

/// «4,5» → 4500.
int parseQty(String input) => _parseScaled(input, 3);

/// Проверяет ввод количества до сохранения или пересчёта остатка.
bool isQtyInputValid(String input, {bool allowEmpty = false}) =>
    _isScaledInputValid(input, allowEmpty: allowEmpty);

bool _isScaledInputValid(String input, {required bool allowEmpty}) {
  final value = input.replaceAll(' ', '').replaceAll(',', '.');
  if (value.isEmpty) return allowEmpty;
  final match = RegExp(r'^(\d{0,9})(?:\.(\d*))?$').firstMatch(value);
  if (match == null) return false;
  return (match.group(1)?.isNotEmpty ?? false) ||
      (match.group(2)?.isNotEmpty ?? false);
}

int _parseScaled(String input, int scale) {
  final s = input.replaceAll(' ', '').replaceAll(',', '.');
  final m = RegExp(r'^(\d{0,9})(?:\.(\d*))?$').firstMatch(s);
  if (m == null) return 0;
  final whole = m.group(1) ?? '';
  var frac = m.group(2) ?? '';
  if (whole.isEmpty && frac.isEmpty) return 0;

  // Округляем половину вверх по первой отброшенной цифре.
  final roundUp = frac.length > scale && frac.codeUnitAt(scale) >= 0x35;
  frac = frac.padRight(scale, '0').substring(0, scale);
  final value = int.parse('${whole.isEmpty ? '0' : whole}$frac');
  return roundUp ? value + 1 : value;
}

/// 150000 → «1500», 150050 → «1500,50». Для подстановки в поле.
String kopecksToInput(int kopecks) {
  if (kopecks % 100 == 0) return '${kopecks ~/ 100}';
  return (kopecks / 100).toStringAsFixed(2).replaceAll('.', ',');
}

/// Пробег с пробелами: 123456 → «123 456».
String formatKm(int km) => _plain.format(km);
