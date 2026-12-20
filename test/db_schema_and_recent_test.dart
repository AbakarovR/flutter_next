import 'package:drift/drift.dart' show Value;
import 'package:drift/native.dart';
import 'package:flutter_next/core/database/app_database.dart';
import 'package:flutter_next/features/inventory/data/inventory_repository.dart';
import 'package:flutter_next/features/orders/data/orders_repository.dart';
import 'package:flutter_test/flutter_test.dart';

Future<AppDatabase> _seededDb() async {
  final db = AppDatabase(NativeDatabase.memory());
  await db
      .into(db.clients)
      .insert(
        ClientsCompanion.insert(id: const Value('c1'), name: 'Иван Петров'),
      );
  await db
      .into(db.vehicles)
      .insert(
        VehiclesCompanion.insert(
          id: const Value('v1'),
          clientId: 'c1',
          plate: 'А123ВС77',
          brand: 'Lada',
          model: 'Vesta',
        ),
      );
  return db;
}

void main() {
  test('в списке все «В работе» и только последние проведённые', () async {
    final db = await _seededDb();
    addTearDown(db.close);

    for (var day = 1; day <= 5; day++) {
      await db
          .into(db.orders)
          .insert(
            OrdersCompanion.insert(
              clientId: 'c1',
              vehicleId: 'v1',
              mileage: 1000,
              status: const Value(OrderStatus.completed),
              completedAt: Value(DateTime(2026, 12, day)),
            ),
          );
    }
    await db
        .into(db.orders)
        .insert(
          OrdersCompanion.insert(
            clientId: 'c1',
            vehicleId: 'v1',
            mileage: 1000,
          ),
        );

    final repo = OrdersRepository(db, InventoryRepository(db));
    final list = await repo.watchRecent(completedLimit: 2).first;

    final drafts = list.where((i) => i.order.status == OrderStatus.draft);
    final done = list
        .where((i) => i.order.status == OrderStatus.completed)
        .toList();
    expect(drafts, hasLength(1));
    expect(done, hasLength(2));
    expect(done.map((i) => i.order.completedAt!.day).toSet(), {4, 5});
  });

  test('новая база сразу содержит триггеры целостности', () async {
    final db = await _seededDb();
    addTearDown(db.close);

    await expectLater(
      db
          .into(db.orders)
          .insert(
            OrdersCompanion.insert(
              clientId: 'c1',
              vehicleId: 'v1',
              mileage: -1,
            ),
          ),
      throwsA(anything),
    );
  });
}
