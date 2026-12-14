import 'package:drift/drift.dart' show Value;
import 'package:drift/native.dart';
import 'package:flutter_next/core/database/app_database.dart';
import 'package:flutter_next/core/utils/app_clock.dart';
import 'package:flutter_next/core/utils/stable_id.dart';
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

  Future<String> draftWith(Product oil, int qtyMilli) async {
    final id = await orders.createDraft(
      clientId: 'c1',
      vehicleId: 'v1',
      mileage: 100000,
    );
    await orders.addProductItem(
      id,
      oil,
      qtyMilli: qtyMilli,
      priceKopecks: oil.priceKopecks,
    );
    return id;
  }

  test('движение с тем же id применяется один раз', () async {
    final oil = await addOil(20000);
    for (var i = 0; i < 2; i++) {
      await inventory.applyMovement(
        id: stableId('test'),
        productId: oil.id,
        kind: MovementKind.sale,
        deltaMilli: -1000,
      );
    }
    expect(await stock(), 19000);
    // начальный приход и одно списание
    expect(await db.select(db.stockMovements).get(), hasLength(2));
  });

  test('второе устройство не задваивает списание при проведении', () async {
    final oil = await addOil(20000);
    final id = await draftWith(oil, 4000);

    // Первое устройство уже провело заказ, и движение дошло сюда раньше,
    // чем статус заказа.
    await inventory.applyMovement(
      id: stableId('sale:$id:${oil.id}:0'),
      productId: oil.id,
      kind: MovementKind.sale,
      deltaMilli: -4000,
      orderId: id,
    );
    await orders.complete(id);

    expect(await stock(), 16000); // списано один раз, а не дважды
    final order = await (db.select(
      db.orders,
    )..where((o) => o.id.equals(id))).getSingle();
    expect(order.status, OrderStatus.completed);
  });

  test('несколько кругов проведено и возвращено, склад сходится', () async {
    final oil = await addOil(20000);
    final id = await draftWith(oil, 4500);

    for (var i = 0; i < 3; i++) {
      await orders.complete(id);
      expect(await stock(), 15500);
      await orders.reopen(id);
      expect(await stock(), 20000);
    }
    // начальный приход + 3 × (списание и возврат)
    expect(await db.select(db.stockMovements).get(), hasLength(7));
  });

  test('восстановление копии не заполняет очередь отправки', () async {
    await addOil(20000);
    final source = await db
        .customSelect('SELECT COUNT(*) AS n FROM sync_outbox')
        .getSingle();
    expect(
      source.read<int>('n'),
      greaterThan(0),
    ); // обычные изменения в очереди

    // Имитируем восстановление: изменения внутри applyRemoteChanges
    // в очередь не попадают.
    await db.customStatement('DELETE FROM sync_outbox');
    await db.applyRemoteChanges(() async {
      await db.delete(db.stockMovements).go();
      await db.delete(db.products).go();
    });
    final after = await db
        .customSelect('SELECT COUNT(*) AS n FROM sync_outbox')
        .getSingle();
    expect(after.read<int>('n'), 0);
  });

  test('часы не отстают от метки сервера', () {
    AppClock.reset();
    addTearDown(AppClock.reset);
    final remote = DateTime.now().add(const Duration(hours: 1));
    AppClock.observe(remote);
    expect(AppClock.now().isBefore(remote), isFalse);
  });

  test('метка далеко в будущем не замораживает часы', () {
    AppClock.reset();
    addTearDown(AppClock.reset);
    AppClock.observe(DateTime.now().add(const Duration(days: 400)));
    expect(
      AppClock.now().difference(DateTime.now()).inMinutes.abs(),
      lessThan(2),
    );
  });

  test('поправка на серверное время', () {
    AppClock.reset();
    addTearDown(AppClock.reset);
    // часы устройства отстают от сервера на 2 часа
    AppClock.syncWithServer(DateTime.now().add(const Duration(hours: 2)));
    final diff = AppClock.now().difference(DateTime.now());
    expect(diff.inMinutes, closeTo(120, 1));
  });
}
