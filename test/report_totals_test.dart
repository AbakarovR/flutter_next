import 'package:drift/drift.dart' show Value;
import 'package:drift/native.dart';
import 'package:flutter_next/core/database/app_database.dart';
import 'package:flutter_next/features/inventory/data/inventory_repository.dart';
import 'package:flutter_next/features/orders/data/orders_repository.dart';
import 'package:flutter_next/features/reports/data/reports_repository.dart';
import 'package:flutter_next/features/reports/report_logic.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  test('итоги отчёта сходятся: заказ, розница и расход', () async {
    final db = AppDatabase(NativeDatabase.memory());
    addTearDown(db.close);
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

    final inventory = InventoryRepository(db);
    final orders = OrdersRepository(db, inventory);
    final reports = ReportsRepository(db, inventory);

    // Масло: продаём по 900 ₽/л, закупка 600 ₽/л, на складе 20 л.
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

    // Заказ: 4 л масла (3600 ₽) и работа 500 ₽.
    final id = await orders.createDraft(
      clientId: 'c1',
      vehicleId: 'v1',
      mileage: 100000,
    );
    await orders.addProductItem(id, oil, qtyMilli: 4000, priceKopecks: 90000);
    await orders.addWorkItem(
      id,
      title: 'Замена масла',
      qtyMilli: 1000,
      priceKopecks: 50000,
    );
    await orders.complete(id);

    // Розница: 1 л за 900 ₽ и расход 1000 ₽.
    expect(
      await reports.sell(oil, qtyMilli: 1000, priceKopecks: 90000),
      isTrue,
    );
    await reports.addExpense('Аренда', 100000);

    final range = rangeFor(Period.day, DateTime.now());
    final lines = await reports.watchOrderLines(range.from, range.to).first;
    final sales = await reports.watchSales(range.from, range.to).first;
    final expenses = await reports.watchExpenses(range.from, range.to).first;
    final report = buildReport(
      ordersCount: 1,
      lines: lines,
      sales: sales,
      expenses: expenses,
      products: {oil.id: oil},
    );

    expect(report.works, 50000); // 500 ₽
    expect(report.goodsInOrders, 360000); // 3600 ₽
    expect(report.retail, 90000); // 900 ₽
    expect(report.revenue, 500000); // 5000 ₽
    expect(report.cost, 300000); // 5 л × 600 ₽ = 3000 ₽
    expect(report.grossProfit, 200000); // 2000 ₽
    expect(report.expenses, 100000); // 1000 ₽
    expect(report.netProfit, 100000); // 1000 ₽
    expect(report.avgCheck, 410000); // (500 + 3600) ₽ на один заказ
    expect(report.products.single.qty, 5000); // 5 л
  });
}
