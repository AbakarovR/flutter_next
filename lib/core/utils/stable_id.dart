import 'package:uuid/uuid.dart';

const _uuid = Uuid();

/// Одинаковый ключ всегда даёт одинаковый UUID (версия 5).
/// Так два устройства, независимо проводящие один заказ, создают
/// движение склада с одним и тем же id, и при синхронизации оно
/// не задвоится.
String stableId(String key) => _uuid.v5(Namespace.url.value, 'oilpro:$key');
