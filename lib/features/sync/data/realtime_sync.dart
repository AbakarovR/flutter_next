import 'dart:async';

import 'package:flutter/foundation.dart' show ValueNotifier;
import 'package:supabase_flutter/supabase_flutter.dart'
    show
        PostgresChangeEvent,
        PostgresChangeFilter,
        PostgresChangeFilterType,
        RealtimeChannel,
        RealtimeSubscribeStatus,
        SupabaseClient;

/// Мгновенное оповещение: когда другое устройство что-то изменило, сервер
/// сообщает об этом, и мы забираем изменения через пару секунд. Если связь
/// с оповещениями пропадёт, ничего не ломается: обычный опрос всё равно
/// догонит.
class RealtimeSync {
  RealtimeSync(this._onChange);

  static const _tables = [
    'clients',
    'vehicles',
    'products',
    'orders',
    'order_items',
    'stock_movements',
    'payments',
    'sales',
    'expenses',
  ];

  final void Function() _onChange;
  SupabaseClient? _client;
  RealtimeChannel? _channel;
  String? _workspaceId;
  Timer? _debounce;
  bool _connected = false;

  /// Для экрана синхронизации: подключены ли оповещения и почему нет.
  final ValueNotifier<String> state = ValueNotifier('не подключены');

  bool get connected => _connected;

  /// Подписывается на изменения мастерской. Безопасно вызывать много раз:
  /// живая подписка не пересоздаётся, мёртвая создаётся заново.
  Future<void> ensure(SupabaseClient client, String workspaceId) async {
    if (_channel != null && _workspaceId == workspaceId) return;
    await stop();

    final channel = client.channel('oilpro-$workspaceId');
    for (final table in _tables) {
      channel.onPostgresChanges(
        event: PostgresChangeEvent.all,
        schema: 'public',
        table: table,
        filter: PostgresChangeFilter(
          type: PostgresChangeFilterType.eq,
          column: 'workspace_id',
          value: workspaceId,
        ),
        callback: (_) => _nudge(),
      );
    }
    channel.subscribe((status, [error]) {
      switch (status) {
        case RealtimeSubscribeStatus.subscribed:
          _connected = true;
          state.value = 'подключены';
        case RealtimeSubscribeStatus.channelError:
          _connected = false;
          state.value = 'ошибка: ${error ?? 'неизвестная'}';
        case RealtimeSubscribeStatus.timedOut:
          _connected = false;
          state.value = 'сервер не ответил';
        case RealtimeSubscribeStatus.closed:
          _connected = false;
          state.value = 'закрыты';
      }
      final dead = status != RealtimeSubscribeStatus.subscribed;
      if (dead && identical(_channel, channel)) {
        // Забываем подписку: следующая синхронизация создаст её заново.
        _channel = null;
        _workspaceId = null;
        unawaited(client.removeChannel(channel));
      }
    });

    _client = client;
    _channel = channel;
    _workspaceId = workspaceId;
  }

  Future<void> stop() async {
    _debounce?.cancel();
    final channel = _channel;
    final client = _client;
    _channel = null;
    _workspaceId = null;
    _connected = false;
    state.value = 'не подключены';
    if (channel != null && client != null) {
      await client.removeChannel(channel);
    }
  }

  void dispose() => unawaited(stop());

  /// Несколько изменений подряд сливаем в одну синхронизацию.
  void _nudge() {
    _debounce?.cancel();
    _debounce = Timer(const Duration(milliseconds: 800), _onChange);
  }
}
