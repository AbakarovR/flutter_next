import 'package:drift/drift.dart';
import '../../../core/utils/stable_id.dart';
import '../../../core/database/app_database.dart';
import '../../../core/utils/app_clock.dart';
import '../../../core/utils/money.dart';
import '../../../core/utils/user_error.dart';

/// Оплату нельзя принять (заказ не проведён, сумма больше остатка и т.п.).
class PaymentNotAllowedException implements UserFacingException {
  const PaymentNotAllowedException(this.message);
  final String message;

  @override
  String toString() => message;
}

/// Неоплаченный остаток проведённого заказа.
class DebtItem {
  const DebtItem({
    required this.orderId,
    required this.clientId,
    required this.clientName,
    required this.plate,
    required this.totalKopecks,
    required this.paidKopecks,
    required this.completedAt,
  });

  final String orderId;
  final String clientId;
  final String clientName;
  final String plate;
  final int totalKopecks;
  final int paidKopecks;
  final DateTime completedAt;

  int get debtKopecks => totalKopecks - paidKopecks;
}

class PaymentsRepository {
  PaymentsRepository(this.db);

  final AppDatabase db;

  Stream<List<Payment>> watchForOrder(String orderId) =>
      (db.select(db.payments)
            ..where((p) => p.orderId.equals(orderId) & p.deletedAt.isNull())
            ..orderBy([
              (p) => OrderingTerm.asc(p.createdAt),
              (p) => OrderingTerm.asc(const CustomExpression<int>('rowid')),
            ]))
          .watch();

  /// Оплаты, принятые за период (для отчёта).
  Stream<List<Payment>> watchBetween(DateTime from, DateTime to) =>
      (db.select(db.payments)
            ..where(
              (p) =>
                  p.deletedAt.isNull() &
                  p.createdAt.isBiggerOrEqualValue(from) &
                  p.createdAt.isSmallerThanValue(to),
            )
            ..orderBy([(p) => OrderingTerm.desc(p.createdAt)]))
          .watch();

  /// Все неоплаченные проведённые заказы, самые старые долги первыми.
  Stream<List<DebtItem>> watchDebts({bool overpaid = false}) {
    const paidSql =
        'COALESCE((SELECT SUM(p.amount_kopecks) FROM payments p '
        'WHERE p.order_id = o.id AND p.deleted_at IS NULL), 0)';
    return db
        .customSelect(
          '''
      SELECT o.id AS order_id, o.client_id AS client_id,
             c.name AS client_name, v.plate AS plate,
             o.total_kopecks AS total, o.completed_at AS completed_at,
             $paidSql AS paid
      FROM orders o
      JOIN clients c ON c.id = o.client_id
      JOIN vehicles v ON v.id = o.vehicle_id
      WHERE o.status = 'completed' AND o.deleted_at IS NULL
      AND o.total_kopecks ${overpaid ? '<' : '>'} $paidSql
      ORDER BY o.completed_at ASC
      ''',
          readsFrom: {db.orders, db.payments, db.clients, db.vehicles},
        )
        .watch()
        .map(
          (rows) => [
            for (final r in rows)
              DebtItem(
                orderId: r.read<String>('order_id'),
                clientId: r.read<String>('client_id'),
                clientName: r.read<String>('client_name'),
                plate: r.read<String>('plate'),
                totalKopecks: r.read<int>('total'),
                paidKopecks: r.read<int>('paid'),
                completedAt:
                    r.readNullable<DateTime>('completed_at') ??
                    DateTime.fromMillisecondsSinceEpoch(0),
              ),
          ],
        );
  }

  Future<int> _paid(String orderId) async {
    final sum = db.payments.amountKopecks.sum();
    final row =
        await (db.selectOnly(db.payments)
              ..addColumns([sum])
              ..where(
                db.payments.orderId.equals(orderId) &
                    db.payments.deletedAt.isNull(),
              ))
            .getSingle();
    return row.read(sum) ?? 0;
  }

  /// Неоплаченный остаток проведённого заказа. Для незавершённого 0.
  Future<int> debtOf(String orderId) async {
    final order =
        await (db.select(db.orders)
              ..where((o) => o.id.equals(orderId) & o.deletedAt.isNull()))
            .getSingleOrNull();
    if (order == null || order.status != OrderStatus.completed) return 0;
    return order.totalKopecks - await _paid(orderId);
  }

  Future<void> addPayment(
    String orderId,
    int amountKopecks,
    PaymentMethod method, {
    String? note,
    String? id,
  }) {
    if (amountKopecks <= 0) {
      throw ArgumentError('Сумма оплаты должна быть больше нуля.');
    }
    return db.transaction(() async {
      final order =
          await (db.select(db.orders)
                ..where((o) => o.id.equals(orderId) & o.deletedAt.isNull()))
              .getSingleOrNull();
      if (order == null) {
        throw const PaymentNotAllowedException('Заказ не найден.');
      }
      if (order.status != OrderStatus.completed) {
        throw const PaymentNotAllowedException(
          'Оплату можно принять после проведения заказа.',
        );
      }
      final debt = order.totalKopecks - await _paid(orderId);
      if (debt <= 0) {
        throw const PaymentNotAllowedException('Заказ уже оплачен полностью.');
      }
      if (amountKopecks > debt) {
        throw PaymentNotAllowedException(
          'Сумма больше остатка к оплате (${formatMoney(debt)}).',
        );
      }
      final now = AppClock.now();
      final trimmed = note?.trim();
      await db
          .into(db.payments)
          .insert(
            PaymentsCompanion.insert(
              id: id == null ? const Value.absent() : Value(id),
              orderId: orderId,
              amountKopecks: amountKopecks,
              method: Value(method),
              note: Value(trimmed == null || trimmed.isEmpty ? null : trimmed),
              createdAt: Value(now),
              updatedAt: Value(now),
            ),
          );
    });
  }

  /// Принять весь остаток одним платежом.
  Future<void> payRemaining(String orderId, PaymentMethod method) =>
      db.transaction(() async {
        final debt = await debtOf(orderId);
        if (debt <= 0) return;
        // Считаем и удалённые оплаты, чтобы id не повторился.
        final all = await (db.select(
          db.payments,
        )..where((p) => p.orderId.equals(orderId))).get();
        await addPayment(
          orderId,
          debt,
          method,
          id: stableId('pay-full:$orderId:${all.length}'),
        );
      });

  /// Оплата записана по ошибке: убираем (мягкое удаление).
  Future<void> removePayment(Payment payment) {
    final now = AppClock.now();
    return (db.update(db.payments)..where((p) => p.id.equals(payment.id)))
        .write(PaymentsCompanion(deletedAt: Value(now), updatedAt: Value(now)));
  }
}
