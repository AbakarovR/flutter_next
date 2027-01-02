import 'package:drift/drift.dart';
import '../../../core/utils/user_error.dart';
import '../../../core/database/app_database.dart';
import '../../../core/utils/money.dart';
import '../../inventory/data/inventory_repository.dart';
import '../order_ext.dart';
import '../../../core/utils/stable_id.dart';
import '../../../core/utils/app_clock.dart';
import '../../../core/utils/plate.dart';

/// Заказ вместе с клиентом и автомобилем: так экраны получают всё одним запросом.
class OrderListItem {
  OrderListItem(this.order, this.client, this.vehicle);
  final Order order;
  final Client client;
  final Vehicle vehicle;
}

/// Попытка изменить заказ, который уже проведён или удалён.
class OrderNotEditableException implements UserFacingException {
  const OrderNotEditableException();

  @override
  String toString() => 'Заказ проведён: сначала верните его в работу.';
}

/// Заказ с принятыми деньгами нельзя удалить: сумма молча пропала бы из кассы.
class OrderHasPaymentsException implements UserFacingException {
  const OrderHasPaymentsException();

  @override
  String toString() =>
      'По заказу записана оплата. Если деньги вернули клиенту или она внесена '
      'по ошибке, сначала уберите её в заказе свайпом, потом удалите заказ.';
}

typedef PlannedMovement = ({String id, String productId, int deltaMilli});

class OrdersRepository {
  OrdersRepository(this.db, this.inventory);
  final AppDatabase db;

  /// Склад нужен, чтобы списывать товар через единую точку applyMovement.
  final InventoryRepository inventory;

  // ───────────── Чтение ─────────────

  /// Заказы + клиент + авто. Удалённость клиента и авто НЕ фильтруем:
  /// старый заказ должен показываться, даже если машину потом убрали.
  JoinedSelectStatement _base() => db.select(db.orders).join([
    innerJoin(db.clients, db.clients.id.equalsExp(db.orders.clientId)),
    innerJoin(db.vehicles, db.vehicles.id.equalsExp(db.orders.vehicleId)),
  ]);

  OrderListItem _toItem(TypedResult r) => OrderListItem(
    r.readTable(db.orders),
    r.readTable(db.clients),
    r.readTable(db.vehicles),
  );

  /// Поиск по всей истории. Имена сравниваем в Dart, потому что SQLite
  /// не умеет менять регистр кириллицы. Целиком грузим только найденное.
  Stream<List<OrderListItem>> watchSearch(String query, {int limit = 100}) {
    final q = query.trim().toLowerCase();
    final plate = normalizePlate(q);
    return db
        .customSelect(
          'SELECT o.id AS id, c.name AS name, v.plate AS plate '
          'FROM orders o '
          'JOIN clients c ON c.id = o.client_id '
          'JOIN vehicles v ON v.id = o.vehicle_id '
          'WHERE o.deleted_at IS NULL '
          'ORDER BY o.created_at DESC',
          readsFrom: {db.orders, db.clients, db.vehicles},
        )
        .watch()
        .asyncMap((rows) async {
          final ids = <String>[];
          for (final r in rows) {
            final found =
                r.read<String>('name').toLowerCase().contains(q) ||
                (plate.isNotEmpty && r.read<String>('plate').contains(plate));
            if (!found) continue;
            ids.add(r.read<String>('id'));
            if (ids.length == limit) break;
          }
          if (ids.isEmpty) return <OrderListItem>[];
          return (_base()
                ..where(db.orders.id.isIn(ids))
                ..orderBy([OrderingTerm.desc(db.orders.createdAt)]))
              .map(_toItem)
              .get();
        });
  }

  /// Все заказы «В работе» и [completedLimit] последних проведённых.
  /// Остальная история в обычном списке не нужна: её находит поиск.
  Stream<List<OrderListItem>> watchRecent({required int completedLimit}) {
    final recentCompleted = db.selectOnly(db.orders)
      ..addColumns([db.orders.id])
      ..where(
        db.orders.deletedAt.isNull() &
            db.orders.status.equalsValue(OrderStatus.completed),
      )
      ..orderBy([OrderingTerm.desc(db.orders.completedAt)])
      ..limit(completedLimit);

    return (_base()
          ..where(
            db.orders.deletedAt.isNull() &
                (db.orders.status.equalsValue(OrderStatus.draft) |
                    db.orders.id.isInQuery(recentCompleted)),
          )
          ..orderBy([OrderingTerm.desc(db.orders.createdAt)]))
        .map(_toItem)
        .watch();
  }

  Stream<OrderListItem?> watchOrder(String id) =>
      (_base()..where(db.orders.id.equals(id) & db.orders.deletedAt.isNull()))
          .map(_toItem)
          .watchSingleOrNull();

  Stream<List<OrderItem>> watchItems(String orderId) =>
      (db.select(db.orderItems)
            ..where((i) => i.orderId.equals(orderId) & i.deletedAt.isNull())
            ..orderBy([(i) => OrderingTerm.asc(i.createdAt)]))
          .watch();

  Future<List<OrderItem>> _activeItems(String orderId) => (db.select(
    db.orderItems,
  )..where((i) => i.orderId.equals(orderId) & i.deletedAt.isNull())).get();

  Future<Order> _getOrder(String id) =>
      (db.select(db.orders)..where((o) => o.id.equals(id))).getSingle();

  /// Менять состав и пробег можно только у живого заказа «В работе».
  /// Защита на уровне данных: интерфейс и синхронизация не обойдут её.
  Future<void> _requireDraft(String orderId) async {
    final order =
        await (db.select(db.orders)
              ..where((o) => o.id.equals(orderId) & o.deletedAt.isNull()))
            .getSingleOrNull();
    if (order == null || order.status != OrderStatus.draft) {
      throw const OrderNotEditableException();
    }
  }

  /// «Номер круга»: сколько раз этот заказ уже возвращали в работу по этому
  /// товару. Возврат всегда пишется движением «корректировка» с id заказа,
  /// других таких движений нет. Удалённые записи тоже считаются, чтобы id
  /// никогда не повторялся.
  Future<int> _reopenRound(String orderId, String productId) async {
    final count = db.stockMovements.id.count();
    final row =
        await (db.selectOnly(db.stockMovements)
              ..addColumns([count])
              ..where(
                db.stockMovements.orderId.equals(orderId) &
                    db.stockMovements.productId.equals(productId) &
                    db.stockMovements.kind.equalsValue(MovementKind.adjustment),
              ))
            .getSingle();
    return row.read(count) ?? 0;
  }

  // ───────────── Создание и состав ─────────────

  /// Новый заказ в статусе «В работе». Возвращает его id.
  Future<String> createDraft({
    required String clientId,
    required String vehicleId,
    required int mileage,
  }) async {
    final id = newId();
    await db
        .into(db.orders)
        .insert(
          OrdersCompanion.insert(
            id: Value(id),
            clientId: clientId,
            vehicleId: vehicleId,
            mileage: mileage,
          ),
        );
    return id;
  }

  /// Пересчитывает итог заказа. Вызывается после каждого изменения состава.
  Future<void> _recalc(String orderId) async {
    final items = await _activeItems(orderId);
    final total = items.fold<int>(0, (sum, i) => sum + i.sumKopecks);
    await (db.update(db.orders)..where((o) => o.id.equals(orderId))).write(
      OrdersCompanion(
        totalKopecks: Value(total),
        updatedAt: Value(AppClock.now()),
      ),
    );
  }

  /// Добавить товар. Если такой уже есть в заказе, увеличиваем количество.
  Future<void> addProductItem(
    String orderId,
    Product p, {
    required int qtyMilli,
    required int priceKopecks,
  }) {
    if (qtyMilli <= 0 || priceKopecks < 0) {
      throw ArgumentError(
        'Количество должно быть положительным, цена — неотрицательной.',
      );
    }
    return db.transaction(() async {
      await _requireDraft(orderId);
      // Сливаем только строки с той же ценой: иначе новое добавление
      // незаметно изменяло бы цену уже внесённого количества.
      final existing =
          (await (db.select(db.orderItems)..where(
                    (i) =>
                        i.orderId.equals(orderId) &
                        i.productId.equals(p.id) &
                        i.title.equals(p.name) &
                        i.priceKopecks.equals(priceKopecks) &
                        i.deletedAt.isNull(),
                  ))
                  .get())
              .firstOrNull;

      if (existing != null) {
        await (db.update(
          db.orderItems,
        )..where((i) => i.id.equals(existing.id))).write(
          OrderItemsCompanion(
            qtyMilli: Value(existing.qtyMilli + qtyMilli),
            updatedAt: Value(AppClock.now()),
          ),
        );
      } else {
        await db
            .into(db.orderItems)
            .insert(
              OrderItemsCompanion.insert(
                orderId: orderId,
                productId: Value(p.id),
                kind: ItemKind.product,
                title: p.name, // снимок названия
                priceKopecks: priceKopecks, // снимок цены
                qtyMilli: Value(qtyMilli),
              ),
            );
      }
      await _recalc(orderId);
    });
  }

  /// Добавить работу (услугу). Товара на складе у неё нет.
  Future<void> addWorkItem(
    String orderId, {
    required String title,
    required int qtyMilli,
    required int priceKopecks,
  }) => db.transaction(() async {
    await _requireDraft(orderId);
    if (title.trim().isEmpty || qtyMilli <= 0 || priceKopecks < 0) {
      throw ArgumentError(
        'Работа должна иметь название, положительное количество и неотрицательную цену.',
      );
    }
    await db
        .into(db.orderItems)
        .insert(
          OrderItemsCompanion.insert(
            orderId: orderId,
            kind: ItemKind.work,
            title: title.trim(),
            priceKopecks: priceKopecks,
            qtyMilli: Value(qtyMilli),
          ),
        );
    await _recalc(orderId);
  });

  Future<void> updateItem(
    OrderItem item, {
    required String title,
    required int qtyMilli,
    required int priceKopecks,
  }) => db.transaction(() async {
    await _requireDraft(item.orderId);
    if (qtyMilli <= 0 ||
        priceKopecks < 0 ||
        (item.kind == ItemKind.work && title.trim().isEmpty)) {
      throw ArgumentError(
        'Проверьте название, количество и цену строки заказа.',
      );
    }
    await (db.update(db.orderItems)..where((i) => i.id.equals(item.id))).write(
      OrderItemsCompanion(
        title: Value(title.trim()),
        qtyMilli: Value(qtyMilli),
        priceKopecks: Value(priceKopecks),
        updatedAt: Value(AppClock.now()),
      ),
    );
    await _recalc(item.orderId);
  });

  Future<void> removeItem(OrderItem item) => db.transaction(() async {
    await _requireDraft(item.orderId);
    final now = AppClock.now();
    await (db.update(db.orderItems)..where((i) => i.id.equals(item.id))).write(
      OrderItemsCompanion(deletedAt: Value(now), updatedAt: Value(now)),
    );
    await _recalc(item.orderId);
  });

  /// Возвращает товарные строки заказа к снимку [snapshot]: те же строки,
  /// количества и цены. Строки, добавленные позже, убираются.
  Future<void> restoreProductItems(String orderId, List<OrderItem> snapshot) =>
      db.transaction(() async {
        await _requireDraft(orderId);
        final now = AppClock.now();
        // Сначала убираем все товарные строки...
        await (db.update(db.orderItems)..where(
              (i) =>
                  i.orderId.equals(orderId) &
                  i.kind.equalsValue(ItemKind.product) &
                  i.deletedAt.isNull(),
            ))
            .write(
              OrderItemsCompanion(deletedAt: Value(now), updatedAt: Value(now)),
            );
        // ...затем возвращаем те, что были, с прежними значениями.
        for (final item in snapshot.where((i) => i.kind == ItemKind.product)) {
          await (db.update(
            db.orderItems,
          )..where((i) => i.id.equals(item.id))).write(
            OrderItemsCompanion(
              title: Value(item.title),
              qtyMilli: Value(item.qtyMilli),
              priceKopecks: Value(item.priceKopecks),
              deletedAt: const Value(null),
              updatedAt: Value(now),
            ),
          );
        }
        await _recalc(orderId);
      });

  Future<void> setMileage(String orderId, int km) {
    if (km < 0 || km > 10000000) {
      throw ArgumentError('Пробег должен быть от 0 до 10 000 000 км.');
    }
    return db.transaction(() async {
      await _requireDraft(orderId);
      await (db.update(db.orders)..where((o) => o.id.equals(orderId))).write(
        OrdersCompanion(mileage: Value(km), updatedAt: Value(AppClock.now())),
      );
    });
  }

  /// Удалять можно только заказ «В работе» без оплат.
  Future<void> softDeleteOrder(String id) => db.transaction(() async {
    if ((await _getOrder(id)).status != OrderStatus.draft) return;
    final paid =
        await (db.select(db.payments)
              ..where((p) => p.orderId.equals(id) & p.deletedAt.isNull())
              ..limit(1))
            .get();
    if (paid.isNotEmpty) throw const OrderHasPaymentsException();
    final now = AppClock.now();
    await (db.update(db.orderItems)..where((i) => i.orderId.equals(id))).write(
      OrderItemsCompanion(deletedAt: Value(now), updatedAt: Value(now)),
    );
    await (db.update(db.orders)..where((o) => o.id.equals(id))).write(
      OrdersCompanion(deletedAt: Value(now), updatedAt: Value(now)),
    );
  });

  // ───────────── Проведение ─────────────

  /// Каких товаров не хватает на складе. Пустой список = всё есть.
  Future<List<String>> shortages(String orderId) async {
    final result = <String>[];
    final items = await _activeItems(orderId);
    for (final i in items.where((i) => i.productId != null)) {
      final p = await (db.select(
        db.products,
      )..where((t) => t.id.equals(i.productId!))).getSingle();
      if (p.stockMilli < i.qtyMilli) {
        result.add(
          '${p.name}: нужно ${formatQty(i.qtyMilli)} ${p.unit}, '
          'есть ${formatQty(p.stockMilli)}',
        );
      }
    }
    return result;
  }

  /// Что спишется при проведении. Единственное место, где строятся id.
  Future<({int total, List<PlannedMovement> movements})> planCompletion(
    String orderId,
  ) => db.transaction(() async {
    final items = await _activeItems(orderId);
    final need = <String, int>{};
    for (final i in items) {
      final p = i.productId;
      if (p != null) {
        need.update(p, (q) => q + i.qtyMilli, ifAbsent: () => i.qtyMilli);
      }
    }
    final movements = <PlannedMovement>[];
    for (final e in need.entries) {
      final round = await _reopenRound(orderId, e.key);
      movements.add((
        id: stableId('sale:$orderId:${e.key}:$round'),
        productId: e.key,
        deltaMilli: -e.value,
      ));
    }
    return (
      total: items.fold<int>(0, (s, i) => s + i.sumKopecks),
      movements: movements,
    );
  });

  /// Провести заказ: списать товары, записать снимок закупки, сменить статус,
  /// обновить пробег авто. Всё в одной транзакции.
  Future<void> complete(String orderId, {bool serverConfirmed = false}) =>
      db.transaction(() async {
        final order = await _getOrder(orderId);
        if (order.status == OrderStatus.completed) return;
        final items = await _activeItems(orderId);
        if (items.isEmpty) return;

        // Сначала сверяем весь заказ по свежим остаткам в рамках транзакции.
        // Суммирование по товару также защищает от повторяющихся строк заказа.
        final requiredByProduct = <String, int>{};
        for (final item in items) {
          final productId = item.productId;
          if (productId != null) {
            requiredByProduct.update(
              productId,
              (qty) => qty + item.qtyMilli,
              ifAbsent: () => item.qtyMilli,
            );
          }
        }
        final shortages = <StockShortage>[];
        for (final entry in requiredByProduct.entries) {
          final product = await (db.select(
            db.products,
          )..where((p) => p.id.equals(entry.key))).getSingle();
          if (product.stockMilli < entry.value) {
            shortages.add(
              StockShortage(
                productName: product.name,
                availableMilli: product.stockMilli,
                requiredMilli: entry.value,
                unit: product.unit,
              ),
            );
          }
        }
        if (shortages.isNotEmpty && !serverConfirmed) {
          throw InsufficientStockException(shortages);
        }

        // Id движений детерминированы, поэтому дважды товар не спишется.
        for (final m in (await planCompletion(orderId)).movements) {
          await inventory.applyMovement(
            id: m.id,
            productId: m.productId,
            kind: MovementKind.sale,
            deltaMilli: m.deltaMilli,
            note: 'Заказ-наряд',
            orderId: orderId,
            allowNegative: serverConfirmed,
          );
        }

        // Снимок закупочной цены: по нему считается прибыль в отчёте.
        for (final i in items.where((i) => i.productId != null)) {
          final p = await (db.select(
            db.products,
          )..where((t) => t.id.equals(i.productId!))).getSingle();
          await (db.update(
            db.orderItems,
          )..where((t) => t.id.equals(i.id))).write(
            OrderItemsCompanion(
              costKopecks: Value(p.costKopecks),
              updatedAt: Value(AppClock.now()),
            ),
          );
        }

        final completedAt = AppClock.now();
        await (db.update(db.orders)..where((o) => o.id.equals(orderId))).write(
          OrdersCompanion(
            status: const Value(OrderStatus.completed),
            completedAt: Value(completedAt),
            totalKopecks: Value(items.fold<int>(0, (s, i) => s + i.sumKopecks)),
            updatedAt: Value(completedAt),
          ),
        );

        // Пробег в карточке авто только растёт: меньшее значение не пишем.
        final v = await (db.select(
          db.vehicles,
        )..where((t) => t.id.equals(order.vehicleId))).getSingle();
        if (order.mileage > v.mileage) {
          await (db.update(db.vehicles)..where((t) => t.id.equals(v.id))).write(
            VehiclesCompanion(
              mileage: Value(order.mileage),
              updatedAt: Value(AppClock.now()),
            ),
          );
        }
      });

  /// Вернуть заказ в работу. Товары возвращаются на склад.
  ///
  /// Считаем ИТОГ всех движений по этому заказу и гасим его. Так выходит
  /// правильно, даже если заказ уже проводили и возвращали раньше.
  Future<void> reopen(String orderId) => db.transaction(() async {
    final order = await _getOrder(orderId);
    if (order.status != OrderStatus.completed) return;

    final moves = await (db.select(
      db.stockMovements,
    )..where((m) => m.orderId.equals(orderId) & m.deletedAt.isNull())).get();

    final net = <String, int>{}; // товар → общее изменение
    for (final m in moves) {
      net[m.productId] = (net[m.productId] ?? 0) + m.deltaMilli;
    }
    for (final e in net.entries.where((e) => e.value != 0)) {
      final round = await _reopenRound(orderId, e.key);
      await inventory.applyMovement(
        id: stableId('reopen:$orderId:${e.key}:$round'),
        productId: e.key,
        kind: MovementKind.adjustment,
        deltaMilli: -e.value,
        note: 'Отмена заказа',
        orderId: orderId,
      );
    }

    await (db.update(db.orders)..where((o) => o.id.equals(orderId))).write(
      OrdersCompanion(
        status: const Value(OrderStatus.draft),
        completedAt: const Value(null),
        updatedAt: Value(AppClock.now()),
      ),
    );
  });
}
