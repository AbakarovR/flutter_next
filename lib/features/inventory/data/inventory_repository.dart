import 'package:drift/drift.dart';
import '../../../core/utils/user_error.dart';
import '../../../core/database/app_database.dart';
import '../../../core/utils/money.dart';
import '../../../core/utils/app_clock.dart';

/// Нарушение складского ограничения. Остаток товара не может стать
/// отрицательным при любом движении, независимо от того, какой экран его
/// инициировал.
class StockShortage {
  const StockShortage({
    required this.productName,
    required this.availableMilli,
    required this.requiredMilli,
    required this.unit,
  });

  final String productName;
  final int availableMilli;
  final int requiredMilli;
  final String unit;

  @override
  String toString() =>
      '$productName: нужно ${formatQty(requiredMilli)} $unit, '
      'есть ${formatQty(availableMilli)}';
}

class InsufficientStockException implements UserFacingException {
  const InsufficientStockException(this.shortages);

  final List<StockShortage> shortages;

  @override
  String toString() => shortages.join('\n');
}

class InventoryRepository {
  InventoryRepository(this.db);
  final AppDatabase db;

  // ───────────── Чтение ─────────────

  Stream<List<Product>> watchProducts() {
    return (db.select(
      db.products,
    )..where((p) => p.deletedAt.isNull())).watch().map(
      (list) => [...list]
        ..sort((a, b) => a.name.toLowerCase().compareTo(b.name.toLowerCase())),
    );
  }

  Stream<Product?> watchProduct(String id) {
    return (db.select(db.products)
          ..where((p) => p.id.equals(id) & p.deletedAt.isNull()))
        .watchSingleOrNull();
  }

  /// Последние 50 движений по товару, новые сверху.
  Stream<List<StockMovement>> watchMovements(String productId) {
    return (db.select(db.stockMovements)
          ..where((m) => m.productId.equals(productId) & m.deletedAt.isNull())
          ..orderBy([
            (m) => OrderingTerm.desc(m.createdAt),
            // Время хранится с точностью до секунды: при равенстве
            // новее та запись, что добавлена позже.
            (m) => OrderingTerm.desc(const CustomExpression<int>('rowid')),
          ])
          ..limit(50))
        .watch();
  }

  // ───────────── Товары ─────────────

  Future<void> addProduct({
    required String name,
    required ProductKind kind,
    required String unit,
    required int priceKopecks,
    required int costKopecks,
    required int minStockMilli,
    GearboxType? gearbox,
    int initialStockMilli = 0,
  }) {
    if (priceKopecks < 0 ||
        costKopecks < 0 ||
        minStockMilli < 0 ||
        initialStockMilli < 0) {
      throw ArgumentError('Цена и остаток не могут быть отрицательными.');
    }
    return db.transaction(() async {
      final id = newId();
      await db
          .into(db.products)
          .insert(
            ProductsCompanion.insert(
              id: Value(id),
              name: name.trim(),
              kind: kind,
              unit: Value(unit),
              priceKopecks: Value(priceKopecks),
              costKopecks: Value(costKopecks),
              minStockMilli: Value(minStockMilli),
              gearbox: Value(gearbox),
            ),
          );
      // Начальный остаток это тоже приход, поэтому идёт через журнал.
      if (initialStockMilli > 0) {
        await applyMovement(
          productId: id,
          kind: MovementKind.receipt,
          deltaMilli: initialStockMilli,
          costKopecks: costKopecks,
          note: 'Начальный остаток',
        );
      }
    });
  }

  /// Обновляет описание товара. Остаток здесь НЕ трогаем:
  /// он меняется только через журнал (приход, корректировка, продажа).
  Future<void> updateProduct(
    String id, {
    required String name,
    required ProductKind kind,
    required String unit,
    required int priceKopecks,
    required int costKopecks,
    required int minStockMilli,
    GearboxType? gearbox,
  }) {
    if (priceKopecks < 0 || costKopecks < 0 || minStockMilli < 0) {
      throw ArgumentError('Цена и остаток не могут быть отрицательными.');
    }
    return (db.update(db.products)..where((p) => p.id.equals(id))).write(
      ProductsCompanion(
        name: Value(name.trim()),
        kind: Value(kind),
        unit: Value(unit),
        priceKopecks: Value(priceKopecks),
        costKopecks: Value(costKopecks),
        minStockMilli: Value(minStockMilli),
        gearbox: Value(gearbox),
        updatedAt: Value(AppClock.now()),
      ),
    );
  }

  /// Старые заказы не пострадают: в строках хранится снимок названия и цены.
  /// Возвращает false, если товар лежит в заказе «В работе».
  Future<bool> softDeleteProduct(String id) {
    final now = AppClock.now();
    return db.transaction(() async {
      final used =
          await (db.select(db.orderItems).join([
                  innerJoin(
                    db.orders,
                    db.orders.id.equalsExp(db.orderItems.orderId),
                  ),
                ])
                ..where(
                  db.orderItems.productId.equals(id) &
                      db.orderItems.deletedAt.isNull() &
                      db.orders.deletedAt.isNull() &
                      db.orders.status.equalsValue(OrderStatus.draft),
                )
                ..limit(1))
              .get();
      if (used.isNotEmpty) return false;

      await (db.update(db.products)..where((p) => p.id.equals(id))).write(
        ProductsCompanion(deletedAt: Value(now), updatedAt: Value(now)),
      );
      return true;
    });
  }

  // ───────────── Движения склада ─────────────

  /// Приход товара.
  Future<void> receive(
    String productId, {
    required int qtyMilli,
    int? costKopecks,
    String? note,
  }) {
    return applyMovement(
      productId: productId,
      kind: MovementKind.receipt,
      deltaMilli: qtyMilli,
      costKopecks: costKopecks,
      note: note,
    );
  }

  /// «Пересчитать»: на полке на самом деле X. Разницу записываем как пересчёт.
  Future<void> adjustTo(String productId, int actualMilli, {String? note}) {
    return db.transaction(() async {
      final p = await _getProduct(productId);
      final delta = actualMilli - p.stockMilli;
      if (delta == 0) return; // ничего не изменилось, журнал не засоряем
      await applyMovement(
        productId: productId,
        kind: MovementKind.adjustment,
        deltaMilli: delta,
        note: note,
      );
    });
  }

  /// ЕДИНСТВЕННОЕ место, где меняется остаток.
  Future<void> applyMovement({
    required String productId,
    required MovementKind kind,
    required int deltaMilli,
    int? costKopecks,
    String? note,
    String? orderId,
    String? id,
    bool allowNegative = false,
  }) {
    final validDelta = switch (kind) {
      MovementKind.receipt => deltaMilli > 0,
      MovementKind.sale => deltaMilli < 0,
      MovementKind.adjustment => deltaMilli != 0,
    };
    if (!validDelta || (costKopecks != null && costKopecks < 0)) {
      throw ArgumentError('Количество не соответствует типу движения склада.');
    }
    // Запись в журнале и новый остаток: либо оба, либо ни одного.
    return db.transaction(() async {
      // Движение с заданным id применяется один раз. Если такое уже есть
      // (например, пришло с другого устройства), второй раз ничего не делаем.
      if (id != null) {
        final existing = await (db.select(
          db.stockMovements,
        )..where((m) => m.id.equals(id))).getSingleOrNull();
        if (existing != null) return;
      }
      final p = await _getProduct(productId);
      final nextStock = p.stockMilli + deltaMilli;
      // Запрещаем только расход в минус. Приход и возврат разрешены всегда,
      // иначе отрицательный остаток невозможно исправить.
      if (!allowNegative && deltaMilli < 0 && nextStock < 0) {
        throw InsufficientStockException([
          StockShortage(
            productName: p.name,
            availableMilli: p.stockMilli,
            requiredMilli: -deltaMilli,
            unit: p.unit,
          ),
        ]);
      }
      final now = AppClock.now();

      await db
          .into(db.stockMovements)
          .insert(
            StockMovementsCompanion.insert(
              id: id == null ? const Value.absent() : Value(id),
              productId: productId,
              kind: kind,
              deltaMilli: deltaMilli,
              costKopecks: Value(costKopecks),
              note: Value(
                (note == null || note.trim().isEmpty) ? null : note.trim(),
              ),
              orderId: Value(orderId),
            ),
          );

      // Для отчётов используем средневзвешенную себестоимость остатка.
      final newCost = kind == MovementKind.receipt && costKopecks != null
          ? _weightedAverageCost(p, deltaMilli, costKopecks)
          : null;
      final costChanged = newCost != null && newCost != p.costKopecks;

      await (db.update(
        db.products,
      )..where((t) => t.id.equals(productId))).write(
        ProductsCompanion(
          stockMilli: Value(nextStock),
          costKopecks: costChanged ? Value(newCost) : const Value.absent(),
          // Изменение одного остатка не является правкой карточки.
          updatedAt: costChanged ? Value(now) : const Value.absent(),
        ),
      );
    });
  }

  Future<Product> _getProduct(String id) =>
      (db.select(db.products)..where((p) => p.id.equals(id))).getSingle();

  int _weightedAverageCost(Product product, int incomingMilli, int unitCost) {
    if (product.stockMilli <= 0) return unitCost;
    final total = product.stockMilli + incomingMilli;
    final numerator =
        BigInt.from(product.stockMilli) * BigInt.from(product.costKopecks) +
        BigInt.from(incomingMilli) * BigInt.from(unitCost);
    return ((numerator + BigInt.from(total ~/ 2)) ~/ BigInt.from(total))
        .toInt();
  }
}
