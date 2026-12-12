import 'package:drift/drift.dart' show Value;
import 'package:drift/native.dart';
import 'package:flutter_next/core/database/app_database.dart';
import 'package:flutter_next/features/inventory/data/inventory_repository.dart';
import 'package:flutter_next/features/orders/data/orders_repository.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  late AppDatabase db;
  late InventoryRepository inventory;
  late OrdersRepository orders;

  setUp(() async {
    db = AppDatabase(NativeDatabase.memory());
    inventory = InventoryRepository(db);
    orders = OrdersRepository(db, inventory);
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
  });

  tearDown(() => db.close());

  Future<Product> addOil(int stockMilli) async {
    await inventory.addProduct(
      name: 'Масло 5W-30',
      kind: ProductKind.oil,
      unit: 'л',
      priceKopecks: 90000,
      costKopecks: 60000,
      minStockMilli: 0,
      initialStockMilli: stockMilli,
    );
    return db.select(db.products).getSingle();
  }

  Future<int> stock() async =>
      (await db.select(db.products).getSingle()).stockMilli;

  test('проведение списывает остаток, возврат в работу возвращает', () async {
    final oil = await addOil(20000);
    final id = await orders.createDraft(
      clientId: 'c1',
      vehicleId: 'v1',
      mileage: 100000,
    );
    await orders.addProductItem(
      id,
      oil,
      qtyMilli: 4500,
      priceKopecks: oil.priceKopecks,
    );

    await orders.complete(id);
    expect(await stock(), 15500);

    await orders.reopen(id);
    expect(await stock(), 20000);
  });

  test('нельзя провести заказ сверх остатка, склад не меняется', () async {
    final oil = await addOil(3000);
    final id = await orders.createDraft(
      clientId: 'c1',
      vehicleId: 'v1',
      mileage: 100000,
    );
    await orders.addProductItem(
      id,
      oil,
      qtyMilli: 4000,
      priceKopecks: oil.priceKopecks,
    );

    expect(
      () => orders.complete(id),
      throwsA(isA<InsufficientStockException>()),
    );
    expect(await stock(), 3000);
  });

  test('проведённый заказ нельзя редактировать', () async {
    final oil = await addOil(20000);
    final id = await orders.createDraft(
      clientId: 'c1',
      vehicleId: 'v1',
      mileage: 100000,
    );
    await orders.addProductItem(
      id,
      oil,
      qtyMilli: 1000,
      priceKopecks: oil.priceKopecks,
    );
    await orders.complete(id);

    expect(
      () => orders.addWorkItem(
        id,
        title: 'Замена масла',
        qtyMilli: 1000,
        priceKopecks: 50000,
      ),
      throwsA(isA<OrderNotEditableException>()),
    );
    expect(
      () => orders.setMileage(id, 120000),
      throwsA(isA<OrderNotEditableException>()),
    );
  });

  test('отрицательный пробег отклоняется до обращения к базе', () async {
    final id = await orders.createDraft(
      clientId: 'c1',
      vehicleId: 'v1',
      mileage: 100000,
    );
    expect(() => orders.setMileage(id, -5), throwsArgumentError);
  });
}
