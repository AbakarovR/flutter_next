import 'package:drift/drift.dart' show Value;
import 'package:drift/native.dart';
import 'package:flutter_next/core/database/app_database.dart';
import 'package:flutter_next/features/clients/client_validation.dart';
import 'package:flutter_next/features/inventory/data/inventory_repository.dart';
import 'package:flutter_next/features/orders/data/orders_repository.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  test('название организации принимается', () {
    expect(ClientValidation.validateName('ООО «Ромашка»'), isNull);
    expect(ClientValidation.validateName('Гараж №5'), isNull);
    expect(ClientValidation.validateName('12345'), isNotNull);
  });

  test('отмена в выборе товара возвращает обе строки с их ценами', () async {
    final db = AppDatabase(NativeDatabase.memory());
    addTearDown(db.close);
    final inventory = InventoryRepository(db);
    final orders = OrdersRepository(db, inventory);
    await db
        .into(db.clients)
        .insert(ClientsCompanion.insert(id: const Value('c1'), name: 'Иван'));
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
    await inventory.addProduct(
      name: 'Фильтр',
      kind: ProductKind.oilFilter,
      unit: 'шт',
      priceKopecks: 50000,
      costKopecks: 30000,
      minStockMilli: 0,
      initialStockMilli: 10000,
    );
    final product = await db.select(db.products).getSingle();
    final id = await orders.createDraft(
      clientId: 'c1',
      vehicleId: 'v1',
      mileage: 1000,
    );
    Future<void> add(int qty, int price) =>
        orders.addProductItem(id, product, qtyMilli: qty, priceKopecks: price);

    await add(1000, 40000);
    await add(1000, 50000);
    final snapshot = await orders.watchItems(id).first;
    await add(3000, 50000);
    await orders.restoreProductItems(id, snapshot);

    final items = await orders.watchItems(id).first;
    expect(items.map((i) => (i.qtyMilli, i.priceKopecks)).toSet(), {
      (1000, 40000),
      (1000, 50000),
    });
    expect((await db.select(db.orders).getSingle()).totalKopecks, 90000);
  });
}
