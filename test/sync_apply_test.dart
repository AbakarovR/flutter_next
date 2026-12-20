import 'package:drift/drift.dart' show Value;
import 'package:drift/native.dart';
import 'package:flutter_next/core/database/app_database.dart';
import 'package:flutter_next/features/inventory/data/inventory_repository.dart';
import 'package:flutter_next/features/sync/data/sync_service.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:supabase_flutter/supabase_flutter.dart' show SupabaseClient;
import 'package:flutter_next/core/utils/app_clock.dart';

/// Облако в этих тестах не вызывается: нужен только объект-заглушка.
class _NoClient extends Fake implements SupabaseClient {}

void main() {
  late AppDatabase db;
  late SyncService sync;

  setUp(() {
    AppClock.reset();
    db = AppDatabase(NativeDatabase.memory());
    sync = SyncService(db, _NoClient());
  });

  tearDown(() => db.close());

  Map<String, dynamic> change(String table, int seq, Map<String, dynamic> d) =>
      {'tbl': table, 'seq': seq, 'data': d};

  Map<String, dynamic> clientData(String id, String name, String updatedAt) => {
    'id': id,
    'workspace_id': 'w1',
    'created_at': '2026-12-01T10:00:00+00:00',
    'updated_at': updatedAt,
    'deleted_at': null,
    'name': name,
    'phone': null,
    'note': null,
  };

  Map<String, dynamic> productData(
    String id,
    int stockMilli,
    String updatedAt,
  ) => {
    'id': id,
    'workspace_id': 'w1',
    'created_at': '2026-12-01T10:00:00+00:00',
    'updated_at': updatedAt,
    'deleted_at': null,
    'name': 'Масло 5W-30',
    'kind': 'oil',
    'unit': 'л',
    'price_kopecks': 90000,
    'cost_kopecks': 60000,
    'stock_milli': stockMilli,
    'min_stock_milli': 0,
    'gearbox': null,
  };

  Future<int> count(String sql) async =>
      (await db.customSelect(sql).getSingle()).read<int>('n');

  test('новая запись применяется, курсор сдвигается', () async {
    final result = await sync.applyPage([
      change(
        'clients',
        5,
        clientData('c1', 'Иван', '2026-12-01T10:00:00+00:00'),
      ),
    ]);

    expect(result.applied, 1);
    expect(result.maxSeq, 5);
    final client = await db.select(db.clients).getSingle();
    expect(client.name, 'Иван');
    final cursor = await db
        .customSelect("SELECT value FROM sync_state WHERE key = 'cursor'")
        .getSingle();
    expect(cursor.read<String>('value'), '5');
  });

  test('локальная версия новее: серверная её не затирает', () async {
    await db
        .into(db.clients)
        .insert(
          ClientsCompanion.insert(
            id: const Value('c1'),
            name: 'Локальный',
            updatedAt: Value(DateTime.utc(2026, 12, 5)),
          ),
        );

    final result = await sync.applyPage([
      change(
        'clients',
        7,
        clientData('c1', 'Старый', '2026-12-01T10:00:00+00:00'),
      ),
    ]);

    expect(result.applied, 0);
    expect((await db.select(db.clients).getSingle()).name, 'Локальный');
  });

  test(
    'серверная версия новее: применяется и снимает запись из очереди',
    () async {
      await db
          .into(db.clients)
          .insert(
            ClientsCompanion.insert(
              id: const Value('c1'),
              name: 'Старый',
              updatedAt: Value(DateTime.utc(2026, 12, 1)),
            ),
          );
      expect(
        await count(
          "SELECT COUNT(*) AS n FROM sync_outbox WHERE record_id = 'c1'",
        ),
        1,
      );

      await sync.applyPage([
        change(
          'clients',
          8,
          clientData('c1', 'Новый', '2026-12-10T10:00:00+00:00'),
        ),
      ]);

      expect((await db.select(db.clients).getSingle()).name, 'Новый');
      expect(
        await count(
          "SELECT COUNT(*) AS n FROM sync_outbox WHERE record_id = 'c1'",
        ),
        0,
      );
    },
  );

  test('локальное удаление ещё не отправлено: запись не воскрешает', () async {
    await db
        .into(db.clients)
        .insert(ClientsCompanion.insert(id: const Value('c1'), name: 'Иван'));
    await (db.delete(db.clients)..where((t) => t.id.equals('c1'))).go();

    await sync.applyPage([
      change(
        'clients',
        9,
        clientData('c1', 'Иван', '2026-12-01T10:00:00+00:00'),
      ),
    ]);

    expect(await db.select(db.clients).get(), isEmpty);
  });

  test('отрицательный остаток с сервера принимается', () async {
    final result = await sync.applyPage([
      change(
        'products',
        3,
        productData('p1', -2000, '2026-12-02T10:00:00+00:00'),
      ),
    ]);

    expect(result.applied, 1);
    expect((await db.select(db.products).getSingle()).stockMilli, -2000);
  });

  test(
    'остаток = серверный + ещё не отправленные движения, без задвоения',
    () async {
      final inventory = InventoryRepository(db);
      await inventory.addProduct(
        name: 'Масло 5W-30',
        kind: ProductKind.oil,
        unit: 'л',
        priceKopecks: 90000,
        costKopecks: 60000,
        minStockMilli: 0,
        initialStockMilli: 5000,
      );
      final id = (await db.select(db.products).getSingle()).id;

      // Сервер ещё не получил наше поступление: у него 0.
      await sync.applyPage([
        change('products', 10, productData(id, 0, '2099-01-01T00:00:00+00:00')),
      ]);
      expect((await db.select(db.products).getSingle()).stockMilli, 5000);

      // Движение отправлено и подтверждено: сервер уже учёл 5000.
      await db.customStatement(
        "DELETE FROM sync_outbox WHERE table_name = 'stock_movements'",
      );
      await sync.applyPage([
        change(
          'products',
          11,
          productData(id, 5000, '2099-01-02T00:00:00+00:00'),
        ),
      ]);
      expect((await db.select(db.products).getSingle()).stockMilli, 5000);
    },
  );
  test('повторное получение той же записи ничего не меняет', () async {
    final page = [
      change(
        'clients',
        4,
        clientData('c1', 'Иван', '2026-12-01T10:00:00+00:00'),
      ),
    ];

    final first = await sync.applyPage(page);
    final second = await sync.applyPage(page);

    expect(first.applied, 1);
    expect(second.applied, 0);
  });
}
