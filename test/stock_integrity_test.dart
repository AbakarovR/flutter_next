import 'package:drift/native.dart';
import 'package:flutter_next/core/database/app_database.dart';
import 'package:flutter_next/features/inventory/data/inventory_repository.dart';
import 'package:flutter_next/features/sync/data/sync_service.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:supabase_flutter/supabase_flutter.dart' show SupabaseClient;

class _NoClient extends Fake implements SupabaseClient {}

void main() {
  late AppDatabase db;
  late InventoryRepository inventory;

  setUp(() async {
    db = AppDatabase(NativeDatabase.memory());
    inventory = InventoryRepository(db);
    await inventory.addProduct(
      name: 'Масло',
      kind: ProductKind.oil,
      unit: 'л',
      priceKopecks: 90000,
      costKopecks: 60000,
      minStockMilli: 0,
    );
  });

  tearDown(() => db.close());

  Future<Product> product() => db.select(db.products).getSingle();

  test('отрицательный остаток можно закрыть приходом', () async {
    await db.customStatement('UPDATE products SET stock_milli = -5000');
    final id = (await product()).id;
    await inventory.receive(id, qtyMilli: 3000, costKopecks: 70000);
    expect((await product()).stockMilli, -2000);
    await inventory.receive(id, qtyMilli: 2000, costKopecks: 70000);
    expect((await product()).stockMilli, 0);
  });

  test('движение остатка не отправляет карточку товара', () async {
    await db.customStatement('DELETE FROM sync_outbox');
    await inventory.receive((await product()).id, qtyMilli: 1000);
    final rows = await db
        .customSelect('SELECT table_name FROM sync_outbox')
        .get();
    expect(rows.map((r) => r.read<String>('table_name')), ['stock_movements']);
  });

  test('курсор не перешагивает через ошибочную запись', () async {
    final sync = SyncService(db, _NoClient());
    final result = await sync.applyPage([
      {
        'tbl': 'clients',
        'seq': 10,
        'data': {
          'id': 'bad',
          'name': '',
          'created_at': '2026-12-01T10:00:00Z',
          'updated_at': '2026-12-01T10:00:00Z',
        },
      },
    ]);
    expect(result.skipped, 1);
    final row = await db
        .customSelect("SELECT value FROM sync_state WHERE key = 'cursor'")
        .getSingle();
    expect(row.read<String>('value'), '9');
  });
}
