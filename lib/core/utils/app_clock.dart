/// Время для меток изменений (updatedAt, deletedAt, completedAt).
///
/// Конфликты при синхронизации решаются по updatedAt, поэтому часы телефона
/// со сбитым временем иначе молча теряли бы правки. AppClock делает два
/// исправления: добавляет поправку «серверное время минус часы устройства»
/// и никогда не выдаёт время раньше самой поздней метки, пришедшей с сервера.
///
/// Поправка живёт в памяти. В пакете синхронизации её нужно сохранять и
/// обновлять при каждом обмене с сервером.
class AppClock {
  AppClock._();

  static const _maxAhead = Duration(days: 1);

  static Duration _offset = Duration.zero;
  static DateTime _floor = DateTime.fromMillisecondsSinceEpoch(0);

  static DateTime now() {
    final t = DateTime.now().add(_offset);
    return t.isBefore(_floor) ? _floor : t;
  }

  /// Вызывать, получив время сервера: узнаём, насколько спешат или отстают
  /// часы устройства.
  static void syncWithServer(DateTime serverNow) {
    _offset = serverNow.difference(DateTime.now());
  }

  /// Вызывать для каждой метки времени, пришедшей с сервера.
  /// Метки дальше чем на сутки вперёд игнорируются: одна испорченная строка
  /// не должна «заморозить» часы.
  static void observe(DateTime remote) {
    final limit = DateTime.now().add(_offset).add(_maxAhead);
    if (remote.isAfter(limit)) return;
    if (remote.isAfter(_floor)) _floor = remote;
  }

  /// Только для тестов.
  static void reset() {
    _offset = Duration.zero;
    _floor = DateTime.fromMillisecondsSinceEpoch(0);
  }
}
