import 'package:drift/drift.dart' show Variable;
import 'package:supabase_flutter/supabase_flutter.dart'
    show PostgrestException, SupabaseClient;
import 'package:flutter/foundation.dart' show visibleForTesting;
import '../../../core/database/app_database.dart';
import '../../../core/utils/app_clock.dart';
import '../../../core/utils/error_log.dart';
import 'sync_queue_repository.dart';

/// Первая привязка: и в облаке, и на устройстве уже есть данные.
class SyncNeedsConfirmation implements Exception {
  const SyncNeedsConfirmation();
}

/// База этого устройства уже привязана к другой мастерской.
class SyncWorkspaceMismatch implements Exception {
  const SyncWorkspaceMismatch();
}

class SyncResult {
  const SyncResult({
    this.pushed = 0,
    this.failed = 0,
    this.pulled = 0,
    this.skipped = 0,
    this.lastError,
  });

  final int pushed;
  final int failed;
  final int pulled;
  final int skipped;
  final String? lastError;
}

/// Короткий понятный текст ошибки обмена.
String describeSyncError(Object error) {
  if (error is PostgrestException) {
    final details = error.details;
    return '${error.message}${details == null ? '' : ' ($details)'}';
  }
  return 'Нет связи с сервером. Проверьте интернет (и VPN, если он нужен).';
}

class _TableSpec {
  const _TableSpec(this.name, this.columns);

  final String name;
  final List<String> columns;

  List<String> get allColumns => [
    'id',
    'created_at',
    'updated_at',
    'deleted_at',
    ...columns,
  ];
}

/// Порядок важен: родители раньше детей (внешние ключи на сервере).
const _tables = <_TableSpec>[
  _TableSpec('clients', ['name', 'phone', 'note']),
  _TableSpec('vehicles', [
    'client_id',
    'plate',
    'vin',
    'brand',
    'model',
    'year',
    'mileage',
  ]),
  _TableSpec('products', [
    'name',
    'kind',
    'unit',
    'price_kopecks',
    'cost_kopecks',
    'stock_milli',
    'min_stock_milli',
    'gearbox',
  ]),
  _TableSpec('orders', [
    'client_id',
    'vehicle_id',
    'mileage',
    'status',
    'completed_at',
    'total_kopecks',
    'note',
  ]),
  _TableSpec('order_items', [
    'order_id',
    'product_id',
    'kind',
    'title',
    'qty_milli',
    'price_kopecks',
    'cost_kopecks',
  ]),
  _TableSpec('stock_movements', [
    'product_id',
    'kind',
    'delta_milli',
    'cost_kopecks',
    'note',
    'order_id',
  ]),
  _TableSpec('payments', ['order_id', 'amount_kopecks', 'method', 'note']),
  _TableSpec('sales', [
    'product_id',
    'title',
    'qty_milli',
    'price_kopecks',
    'cost_kopecks',
    'note',
  ]),
  _TableSpec('expenses', ['title', 'amount_kopecks']),
];

const _dateColumns = {'created_at', 'updated_at', 'deleted_at', 'completed_at'};

/// Колонки товара, которые клиенту разрешено менять на сервере.
/// Остаток (stock_milli) сервер считает сам по движениям склада.
const _productPatchColumns = [
  'updated_at',
  'deleted_at',
  'name',
  'kind',
  'unit',
  'price_kopecks',
  'cost_kopecks',
  'min_stock_milli',
  'gearbox',
];

class _Stats {
  int pushed = 0;
  int failed = 0;
  String? lastError;
}

/// Обмен данными между локальной базой и облаком.
class SyncService {
  SyncService(this.db, this.client) : queue = SyncQueueRepository(db);

  final AppDatabase db;
  final SupabaseClient client;
  final SyncQueueRepository queue;

  static const _pageSize = 500;
  static const _chunkSize = 100;

  /// Номера sync_seq на сервере выдаются до фиксации транзакций, поэтому
  /// читаем с небольшим запасом назад. Повторное применение безопасно.
  static const _margin = 200;

  static bool _running = false;

  static DateTime? _clockCheckedAt;

  /// Часы сверяем раз в 10 минут или после перевода времени на устройстве.
  Future<void> _syncClock() async {
    final last = _clockCheckedAt;
    if (last != null &&
        DateTime.now().difference(last).abs() < const Duration(minutes: 10)) {
      return;
    }
    final raw = await client.rpc('server_time');
    AppClock.syncWithServer(DateTime.parse(raw.toString()));
    _clockCheckedAt = DateTime.now();
  }

  /// К какой мастерской привязана эта база (null, если ещё ни к какой).
  static Future<String?> boundWorkspace(AppDatabase db) async {
    final rows = await db
        .customSelect(
          'SELECT value FROM sync_state WHERE key = ?',
          variables: [Variable.withString('workspace_id')],
        )
        .get();
    return rows.isEmpty ? null : rows.first.read<String>('value');
  }

  Future<SyncResult> run({
    required String workspaceId,
    bool confirmedMerge = false,
  }) async {
    if (_running) return const SyncResult();
    _running = true;
    try {
      await _syncClock();

      await _ensureBound(workspaceId, confirmedMerge);
      final push = await _push(workspaceId);
      final pull = await _pull(workspaceId);
      return SyncResult(
        pushed: push.pushed,
        failed: push.failed,
        pulled: pull.$1,
        skipped: pull.$2,
        lastError: push.lastError,
      );
    } finally {
      _running = false;
    }
  }

  // ───────────── Состояние ─────────────

  Future<String?> _state(String key) async {
    final rows = await db
        .customSelect(
          'SELECT value FROM sync_state WHERE key = ?',
          variables: [Variable.withString(key)],
        )
        .get();
    return rows.isEmpty ? null : rows.first.read<String>('value');
  }

  Future<void> _setState(String key, String value) => db.customStatement(
    'INSERT INTO sync_state (key, value) VALUES (?, ?) '
    'ON CONFLICT(key) DO UPDATE SET value = excluded.value',
    [key, value],
  );

  Future<bool> _localHasData() async {
    final row = await db.customSelect('''
      SELECT (SELECT COUNT(*) FROM clients)
           + (SELECT COUNT(*) FROM products)
           + (SELECT COUNT(*) FROM orders)
           + (SELECT COUNT(*) FROM sales)
           + (SELECT COUNT(*) FROM expenses) AS n
    ''').getSingle();
    return row.read<int>('n') > 0;
  }

  Future<bool> _serverHasData(String workspaceId) async {
    final raw = await client.rpc(
      'pull_changes',
      params: {'p_workspace_id': workspaceId, 'p_after': 0, 'p_limit': 1},
    );
    return (raw as List).isNotEmpty;
  }

  /// Первая привязка: запоминаем мастерскую и ставим в очередь все
  /// существующие данные, чтобы они ушли в облако.
  Future<void> _ensureBound(String workspaceId, bool confirmedMerge) async {
    final bound = await _state('workspace_id');
    if (bound == workspaceId) return;
    if (bound != null) throw const SyncWorkspaceMismatch();

    final localHasData = await _localHasData();
    if (localHasData && !confirmedMerge && await _serverHasData(workspaceId)) {
      throw const SyncNeedsConfirmation();
    }

    await _setState('workspace_id', workspaceId);
    await _setState('cursor', '0');
    if (localHasData) await _enqueueAll();
  }

  Future<void> _enqueueAll() => db.transaction(db.requeueAllForSync);

  // ───────────── Отправка ─────────────

  Future<_Stats> _push(String workspaceId) async {
    final stats = _Stats();
    final pending = await queue.pendingChanges();
    for (final spec in _tables) {
      final mine = pending.where((c) => c.tableName == spec.name);
      final upserts = mine
          .where((c) => c.operation == SyncOperation.upsert)
          .toList();
      final deletes = mine
          .where((c) => c.operation == SyncOperation.delete)
          .toList();
      for (final chunk in _chunks(upserts)) {
        await _pushUpserts(spec, chunk, workspaceId, stats);
      }
      for (final chunk in _chunks(deletes)) {
        await _pushDeletes(spec, chunk, stats);
      }
    }
    // Сверяем только после полной успешной отправки.
    if (stats.failed == 0 && pending.isNotEmpty) {
      try {
        await _reconcile(workspaceId, pending);
      } on PostgrestException catch (error) {
        stats.failed++;
        stats.lastError = 'Сверка заказов: ${describeSyncError(error)}';
      }
    }
    return stats;
  }

  Future<void> _reconcile(String workspaceId, List<SyncChange> pending) async {
    final pushed = {
      for (final c in pending)
        if (c.tableName == 'orders') c.recordId,
    };
    final rows = await db
        .customSelect('SELECT id FROM orders WHERE deleted_at IS NOT NULL')
        .get();
    await client.rpc(
      'reconcile_orders',
      params: {
        'p_workspace_id': workspaceId,
        'p_deleted': [
          for (final r in rows)
            if (pushed.contains(r.read<String>('id'))) r.read<String>('id'),
        ],
      },
    );
  }

  Iterable<List<SyncChange>> _chunks(List<SyncChange> all) sync* {
    for (var i = 0; i < all.length; i += _chunkSize) {
      yield all.sublist(
        i,
        i + _chunkSize > all.length ? all.length : i + _chunkSize,
      );
    }
  }

  Future<void> _pushUpserts(
    _TableSpec spec,
    List<SyncChange> chunk,
    String workspaceId,
    _Stats stats,
  ) async {
    final byId = await _loadRows(spec, [for (final c in chunk) c.recordId]);
    final ready = [
      for (final c in chunk)
        if (byId.containsKey(c.recordId)) c,
    ];
    if (ready.isEmpty) return;
    final rows = [
      for (final c in ready) _toRemote(spec, byId[c.recordId]!, workspaceId),
    ];

    try {
      await _sendUpserts(spec, rows);
      for (final c in ready) {
        await queue.acknowledge(c);
      }
      stats.pushed += ready.length;
    } on PostgrestException {
      // Одна «плохая» строка не должна блокировать остальные.
      for (var i = 0; i < ready.length; i++) {
        try {
          await _sendUpserts(spec, [rows[i]]);
          await queue.acknowledge(ready[i]);
          stats.pushed++;
        } on PostgrestException catch (error) {
          stats.failed++;
          stats.lastError = '${spec.name}: ${describeSyncError(error)}';
        }
      }
    }
    // Ошибки сети (не PostgrestException) уходят выше и прерывают обмен.
  }

  Future<void> _sendUpserts(
    _TableSpec spec,
    List<Map<String, Object?>> rows,
  ) async {
    switch (spec.name) {
      case 'stock_movements':
        // Движения неизменяемы: повтор игнорируется, остаток не задвоится.
        await client
            .from('stock_movements')
            .upsert(rows, onConflict: 'id', ignoreDuplicates: true);
      case 'products':
        // Колонки id/workspace_id/остаток менять нельзя: сначала вставка
        // (если товара ещё нет), затем обновление разрешённых колонок.
        await client
            .from('products')
            .upsert(rows, onConflict: 'id', ignoreDuplicates: true);
        for (final row in rows) {
          await client
              .from('products')
              .update({for (final c in _productPatchColumns) c: row[c]})
              .eq('id', row['id']!);
        }
      default:
        await client.from(spec.name).upsert(rows, onConflict: 'id');
    }
  }

  Future<void> _pushDeletes(
    _TableSpec spec,
    List<SyncChange> chunk,
    _Stats stats,
  ) async {
    if (spec.name == 'stock_movements') {
      // Сервер не принимает удаление движений: компенсируются новыми.
      for (final c in chunk) {
        await queue.acknowledge(c);
      }
      return;
    }
    final now = _iso(_seconds(AppClock.now()));
    try {
      await client
          .from(spec.name)
          .update({'deleted_at': now, 'updated_at': now})
          .inFilter('id', [for (final c in chunk) c.recordId]);
      for (final c in chunk) {
        await queue.acknowledge(c);
      }
      stats.pushed += chunk.length;
    } on PostgrestException catch (error) {
      stats.failed += chunk.length;
      stats.lastError = '${spec.name}: ${describeSyncError(error)}';
    }
  }

  Future<Map<String, Map<String, Object?>>> _loadRows(
    _TableSpec spec,
    List<String> ids,
  ) async {
    final marks = List.filled(ids.length, '?').join(', ');
    final rows = await db
        .customSelect(
          'SELECT * FROM ${spec.name} WHERE id IN ($marks)',
          variables: [for (final id in ids) Variable.withString(id)],
        )
        .get();
    return {
      for (final r in rows)
        r.read<String>('id'): Map<String, Object?>.from(r.data),
    };
  }

  Map<String, Object?> _toRemote(
    _TableSpec spec,
    Map<String, Object?> row,
    String workspaceId,
  ) {
    final out = <String, Object?>{'workspace_id': workspaceId};
    for (final col in spec.allColumns) {
      if (spec.name == 'products' && col == 'stock_milli') continue;
      final value = row[col];
      out[col] = (value is int && _dateColumns.contains(col))
          ? _iso(value)
          : value;
    }
    return out;
  }

  // ───────────── Получение ─────────────

  /// Возвращает (применено, пропущено).
  Future<(int, int)> _pull(String workspaceId) async {
    final cursor = int.tryParse(await _state('cursor') ?? '0') ?? 0;
    var after = cursor > _margin ? cursor - _margin : 0;
    var applied = 0;
    var skipped = 0;
    final touched = <String>{};

    // Страницы приходят в порядке изменения, а не по зависимостям таблиц,
    // поэтому на время получения проверку внешних ключей выключаем и
    // проверяем целостность в конце.
    await db.customStatement('PRAGMA foreign_keys = OFF');
    try {
      int? failedSeq;
      while (true) {
        final raw = await client.rpc(
          'pull_changes',
          params: {
            'p_workspace_id': workspaceId,
            'p_after': after,
            'p_limit': _pageSize,
          },
        );
        final rows = [
          for (final r in raw as List) Map<String, dynamic>.from(r as Map),
        ];
        if (rows.isEmpty) break;

        final page = await applyPage(rows, touched, failedSeq);
        failedSeq = page.failedSeq;
        applied += page.applied;
        skipped += page.skipped;
        if (page.maxSeq > after) after = page.maxSeq;
        if (rows.length < _pageSize) break;
      }
    } finally {
      await db.customStatement('PRAGMA foreign_keys = ON');
    }

    final broken = await db.customSelect('PRAGMA foreign_key_check').get();
    if (broken.isNotEmpty) {
      await ErrorLog.write(
        'Синхронизация: нарушено внешних ключей: ${broken.length}',
        null,
      );
    }

    // Экраны подписаны на таблицы: сообщаем им, что данные изменились.
    _notify(touched);
    return (applied, skipped);
  }

  /// Применяет страницу изменений с сервера одной транзакцией и сдвигает
  /// курсор. Если [touched] не передан, сам уведомляет экраны об изменениях.
  @visibleForTesting
  Future<({int applied, int skipped, int maxSeq, int? failedSeq})> applyPage(
    List<Map<String, dynamic>> rows, [
    Set<String>? touched,
    int? failedBefore,
  ]) async {
    final tables = touched ?? <String>{};
    var failed = failedBefore;
    var maxSeq = 0;
    var ok = 0;
    var bad = 0;

    await db.applyRemoteChanges(() async {
      for (final r in rows) {
        final seq = (r['seq'] as num).toInt();
        if (seq > maxSeq) maxSeq = seq;
        try {
          final data = Map<String, dynamic>.from(r['data'] as Map);
          if (await _applyRow(r['tbl'] as String, data, tables)) ok++;
        } catch (error, stack) {
          bad++;
          if (failed == null || seq < failed!) failed = seq;
          await ErrorLog.write(error, stack);
        }
      }
      // Не перешагиваем через неприменённую запись: запросим её снова.
      final stop = failed;
      final safe = stop == null || maxSeq < stop ? maxSeq : stop - 1;
      final cursor = int.tryParse(await _state('cursor') ?? '0') ?? 0;
      if (safe > cursor) await _setState('cursor', '$safe');
    });

    if (touched == null) _notify(tables);
    return (applied: ok, skipped: bad, maxSeq: maxSeq, failedSeq: failed);
  }

  void _notify(Set<String> touched) => db.markTablesUpdated(
    db.allTables.where((t) => touched.contains(t.actualTableName)),
  );

  Future<bool> _applyRow(
    String tableName,
    Map<String, dynamic> data,
    Set<String> touched,
  ) async {
    final spec = _tables.where((t) => t.name == tableName).firstOrNull;
    if (spec == null) return false; // неизвестная таблица: пропускаем

    final id = data['id'] as String;
    final remote = _fromRemote(spec, data);
    final remoteUpdated = remote['updated_at'] as int?;
    if (remoteUpdated == null) return false;
    AppClock.observe(DateTime.parse(data['updated_at'] as String));

    // Локальное удаление ещё не отправлено: не воскрешаем запись.
    final pendingOp = await _outboxOp(spec.name, id);
    if (pendingOp == 'delete') return false;

    final local = await _localRow(spec.name, id);

    if (spec.name == 'stock_movements') {
      // Движения неизменяемы: если запись уже есть, добавлять нечего.
      await _dropOutbox(spec.name, id);
      if (local != null) return false;
      await _insertLocal(spec, remote, ignoreExisting: true);
      touched.add(spec.name);
      return true;
    }

    final localUpdated = local?['updated_at'] as int?;
    final remoteStock = remote['stock_milli'] as int?;
    final stock = (spec.name == 'products' && remoteStock != null)
        ? remoteStock + await _pendingStock(id)
        : null;

    if (local != null && localUpdated != null && localUpdated > remoteUpdated) {
      // Локальная версия новее и сама уйдёт на сервер. Остаток при этом
      // всё равно берём с сервера: его считают движения.
      if (stock != null && local['stock_milli'] != stock) {
        await db.customStatement(
          'UPDATE products SET stock_milli = ? WHERE id = ?',
          [stock, id],
        );
        touched.add(spec.name);
      }
      return false;
    }

    if (stock != null) remote['stock_milli'] = stock;

    // Уже совпадает с локальной записью и нет неотправленных правок.
    if (local != null && pendingOp == null && _sameAsLocal(local, remote)) {
      return false;
    }

    await _insertLocal(spec, remote);
    await _dropOutbox(spec.name, id);
    touched.add(spec.name);
    return true;
  }

  bool _sameAsLocal(Map<String, Object?> local, Map<String, Object?> remote) {
    for (final entry in remote.entries) {
      if (local[entry.key] != entry.value) return false;
    }
    return true;
  }

  Map<String, Object?> _fromRemote(_TableSpec spec, Map<String, dynamic> data) {
    final out = <String, Object?>{};
    for (final col in spec.allColumns) {
      if (!data.containsKey(col)) continue;
      final value = data[col];
      if (value == null) {
        out[col] = null;
      } else if (_dateColumns.contains(col)) {
        out[col] = _seconds(DateTime.parse(value as String));
      } else if (value is double && value == value.truncateToDouble()) {
        out[col] = value.toInt();
      } else {
        out[col] = value;
      }
    }
    return out;
  }

  Future<void> _insertLocal(
    _TableSpec spec,
    Map<String, Object?> row, {
    bool ignoreExisting = false,
  }) {
    final cols = row.keys.toList();
    final names = cols.map((c) => '"$c"').join(', ');
    final marks = List.filled(cols.length, '?').join(', ');
    final args = [for (final c in cols) row[c]];
    if (ignoreExisting) {
      return db.customStatement(
        'INSERT OR IGNORE INTO ${spec.name} ($names) VALUES ($marks)',
        args,
      );
    }
    final updates = cols
        .where((c) => c != 'id')
        .map((c) => '"$c" = excluded."$c"')
        .join(', ');
    return db.customStatement(
      'INSERT INTO ${spec.name} ($names) VALUES ($marks) '
      'ON CONFLICT(id) DO UPDATE SET $updates',
      args,
    );
  }

  Future<String?> _outboxOp(String table, String id) async {
    final rows = await db
        .customSelect(
          'SELECT operation FROM sync_outbox '
          'WHERE table_name = ? AND record_id = ?',
          variables: [Variable.withString(table), Variable.withString(id)],
        )
        .get();
    return rows.isEmpty ? null : rows.first.read<String>('operation');
  }

  Future<void> _dropOutbox(String table, String id) => db.customStatement(
    'DELETE FROM sync_outbox WHERE table_name = ? AND record_id = ?',
    [table, id],
  );

  Future<Map<String, Object?>?> _localRow(String table, String id) async {
    final rows = await db
        .customSelect(
          'SELECT * FROM $table WHERE id = ?',
          variables: [Variable.withString(id)],
        )
        .get();
    return rows.isEmpty ? null : Map<String, Object?>.from(rows.first.data);
  }

  /// Сумма движений товара, ещё не принятых сервером.
  Future<int> _pendingStock(String productId) async {
    final row = await db
        .customSelect(
          'SELECT COALESCE(SUM(m.delta_milli), 0) AS s '
          'FROM stock_movements m JOIN sync_outbox o '
          "ON o.table_name = 'stock_movements' AND o.record_id = m.id "
          'WHERE m.product_id = ?',
          variables: [Variable.withString(productId)],
        )
        .getSingle();
    return row.read<int>('s');
  }

  // ───────────── Время ─────────────

  static int _seconds(DateTime t) => t.toUtc().millisecondsSinceEpoch ~/ 1000;

  static String _iso(int seconds) => DateTime.fromMillisecondsSinceEpoch(
    seconds * 1000,
    isUtc: true,
  ).toIso8601String();
}
