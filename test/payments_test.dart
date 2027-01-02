import 'dart:convert';
import 'dart:io';

import 'package:drift/drift.dart' show Value;
import 'package:drift/native.dart';
import 'package:flutter_next/core/database/app_database.dart';
import 'package:flutter_next/features/backup/data/backup_service.dart';
import 'package:flutter_next/features/inventory/data/inventory_repository.dart';
import 'package:flutter_next/features/orders/data/orders_repository.dart';
import 'package:flutter_next/features/payments/data/payments_repository.dart';
import 'package:flutter_test/flutter_test.dart';

Future<void> _seedClientAndCar(AppDatabase db) async {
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
}

void main() {
  late AppDatabase db;
  late InventoryRepository inventory;
  late OrdersRepository orders;
  late PaymentsRepository payments;

  setUp(() async {
    db = AppDatabase(NativeDatabase.memory());
    inventory = InventoryRepository(db);
    orders = OrdersRepository(db, inventory);
    payments = PaymentsRepository(db);
    await _seedClientAndCar(db);
  });

  tearDown(() => db.close());

  /// Заказ на 3600 ₽ (4 л по 900 ₽), проведённый или нет.
  Future<String> order({bool complete = true}) async {
    await inventory.addProduct(
      name: 'Масло 5W-30',
      kind: ProductKind.oil,
      unit: 'л',
      priceKopecks: 90000,
      costKopecks: 60000,
      minStockMilli: 0,
      initialStockMilli: 20000,
    );
    final oil = await db.select(db.products).getSingle();
    final id = await orders.createDraft(
      clientId: 'c1',
      vehicleId: 'v1',
      mileage: 100000,
    );
    await orders.addProductItem(id, oil, qtyMilli: 4000, priceKopecks: 90000);
    if (complete) await orders.complete(id);
    return id;
  }

  test('непроведённый заказ оплатить нельзя', () async {
    final id = await order(complete: false);
    expect(
      () => payments.addPayment(id, 1000, PaymentMethod.cash),
      throwsA(isA<PaymentNotAllowedException>()),
    );
  });

  test('частичные оплаты уменьшают долг, переплата отклоняется', () async {
    final id = await order();
    var debts = await payments.watchDebts().first;
    expect(debts.single.debtKopecks, 360000);

    await payments.addPayment(id, 100000, PaymentMethod.card);
    debts = await payments.watchDebts().first;
    expect(debts.single.debtKopecks, 260000);

    expect(
      () => payments.addPayment(id, 300000, PaymentMethod.cash),
      throwsA(isA<PaymentNotAllowedException>()),
    );

    await payments.payRemaining(id, PaymentMethod.cash);
    expect(await payments.watchDebts().first, isEmpty);
    expect(await payments.debtOf(id), 0);
  });

  test('удалённая оплата возвращает долг', () async {
    final id = await order();
    await payments.payRemaining(id, PaymentMethod.transfer);
    expect(await payments.watchDebts().first, isEmpty);

    final payment = await db.select(db.payments).getSingle();
    await payments.removePayment(payment);
    expect((await payments.watchDebts().first).single.debtKopecks, 360000);
  });

  test('заказ с оплатой удалить нельзя, пока оплату не убрали', () async {
    final id = await order();
    await payments.payRemaining(id, PaymentMethod.cash);
    await orders.reopen(id);

    await expectLater(
      orders.softDeleteOrder(id),
      throwsA(isA<OrderHasPaymentsException>()),
    );

    await payments.removePayment(await db.select(db.payments).getSingle());
    await orders.softDeleteOrder(id);
    final deleted = await db.select(db.orders).getSingle();
    expect(deleted.deletedAt, isNotNull);
  });

  test('бэкфил считает старые заказы оплаченными и идемпотентен', () async {
    await db
        .into(db.orders)
        .insert(
          OrdersCompanion.insert(
            id: const Value('11111111-1111-4111-8111-111111111111'),
            clientId: 'c1',
            vehicleId: 'v1',
            mileage: 1000,
            status: const Value(OrderStatus.completed),
            totalKopecks: const Value(100000),
            completedAt: Value(DateTime(2026, 12, 1)),
          ),
        );
    await db.backfillLegacyPayments();
    await db.backfillLegacyPayments(); // повтор ничего не меняет

    final list = await db.select(db.payments).get();
    expect(list, hasLength(1));
    expect(list.single.amountKopecks, 100000);
    expect(list.single.method, PaymentMethod.other);
    expect(list.single.id, '11111111-1111-5111-8111-111111111111');
    expect(await payments.watchDebts().first, isEmpty);
  });

  test(
    'копия сохраняет оплаты, а копия старого формата их досчитывает',
    () async {
      final id = await order();
      await payments.addPayment(id, 100000, PaymentMethod.card);

      final json = await BackupService(db).createBackup();

      // 1) Новая копия: оплаты переносятся как есть, долг сохраняется.
      final target = AppDatabase(NativeDatabase.memory());
      addTearDown(target.close);
      await BackupService(
        target,
        snapshotSink: (_) async {},
      ).restoreBackup(json);
      final restored = await target.select(target.payments).get();
      expect(restored.single.amountKopecks, 100000);
      expect(restored.single.method, PaymentMethod.card);
      expect(
        (await PaymentsRepository(
          target,
        ).watchDebts().first).single.debtKopecks,
        260000,
      );

      // 2) Копия старого формата (без ключа payments): заказ считается оплаченным.
      final legacy = jsonDecode(json) as Map<String, dynamic>;
      (legacy['data'] as Map<String, dynamic>).remove('payments');
      final target2 = AppDatabase(NativeDatabase.memory());
      addTearDown(target2.close);
      await BackupService(
        target2,
        snapshotSink: (_) async {},
      ).restoreBackup(jsonEncode(legacy));
      expect(await PaymentsRepository(target2).watchDebts().first, isEmpty);
      final backfilled = await target2.select(target2.payments).get();
      expect(backfilled.single.method, PaymentMethod.other);
    },
  );

  test(
    'миграция 8 → 9 создаёт оплаты и считает старые заказы оплаченными',
    () async {
      final dir = await Directory.systemTemp.createTemp('oilpro_mig_');
      addTearDown(() => dir.delete(recursive: true));
      final file = File('${dir.path}${Platform.pathSeparator}oilpro.sqlite');

      var old = AppDatabase(NativeDatabase(file));
      await _seedClientAndCar(old);
      await old
          .into(old.orders)
          .insert(
            OrdersCompanion.insert(
              id: const Value('22222222-2222-4222-8222-222222222222'),
              clientId: 'c1',
              vehicleId: 'v1',
              mileage: 1000,
              status: const Value(OrderStatus.completed),
              totalKopecks: const Value(250000),
              completedAt: Value(DateTime(2026, 11, 1)),
            ),
          );
      // Имитируем базу версии 8: таблицы оплат нет, user_version = 8.
      await old.customStatement('DROP TABLE payments');
      await old.customStatement('PRAGMA user_version = 8');
      await old.close();

      final upgraded = AppDatabase(NativeDatabase(file));
      addTearDown(upgraded.close);
      final list = await upgraded.select(upgraded.payments).get();
      expect(list, hasLength(1));
      expect(list.single.amountKopecks, 250000);
      expect(list.single.method, PaymentMethod.other);
      expect(await PaymentsRepository(upgraded).watchDebts().first, isEmpty);
    },
  );
}
