import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../core/database/app_database.dart';
import '../../core/database/database_provider.dart';
import '../reports/report_logic.dart';
import 'data/payments_repository.dart';

final paymentsRepositoryProvider = Provider<PaymentsRepository>(
  (ref) => PaymentsRepository(ref.watch(databaseProvider)),
);

final orderPaymentsProvider = StreamProvider.autoDispose
    .family<List<Payment>, String>(
      (ref, orderId) =>
          ref.watch(paymentsRepositoryProvider).watchForOrder(orderId),
    );

final debtsProvider = StreamProvider<List<DebtItem>>(
  (ref) => ref.watch(paymentsRepositoryProvider).watchDebts(),
);

/// Остаток долга по id заказа: нужен списку заказов для красной метки.
final orderDebtsProvider = Provider<Map<String, int>>((ref) {
  final debts = ref.watch(debtsProvider).value ?? const <DebtItem>[];
  return {for (final d in debts) d.orderId: d.debtKopecks};
});

final paymentsInRangeProvider = StreamProvider.autoDispose
    .family<List<Payment>, Range>(
      (ref, r) =>
          ref.watch(paymentsRepositoryProvider).watchBetween(r.from, r.to),
    );

final overpaidProvider = StreamProvider<List<DebtItem>>(
  (ref) => ref.watch(paymentsRepositoryProvider).watchDebts(overpaid: true),
);
