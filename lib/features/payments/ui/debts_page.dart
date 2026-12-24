import 'package:cupertino_ui/cupertino_ui.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../core/utils/dates.dart';
import '../../../core/utils/money.dart';
import '../../../core/widgets/plate_badge.dart';
import '../../../core/widgets/ui_kit.dart';
import '../../orders/ui/order_details_page.dart';
import '../data/payments_repository.dart';
import '../providers.dart';

/// Неоплаченные проведённые заказы, сгруппированные по клиентам.
class DebtsPage extends ConsumerWidget {
  const DebtsPage({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final debts = ref.watch(debtsProvider).value;
    final overpaid = ref.watch(overpaidProvider).value ?? const <DebtItem>[];
    if (debts == null) {
      return const AppPage(title: 'Долги', children: [Loading()]);
    }

    final byClient = <String, List<DebtItem>>{};
    for (final d in debts) {
      byClient.putIfAbsent(d.clientId, () => []).add(d);
    }
    final total = debts.fold<int>(0, (s, d) => s + d.debtKopecks);

    return AppPage(
      title: 'Долги',
      children: [
        if (debts.isEmpty)
          const EmptyState(
            icon: CupertinoIcons.checkmark_circle,
            text: 'Долгов нет',
          )
        else ...[
          Padding(
            padding: const EdgeInsets.fromLTRB(20, 16, 20, 4),
            child: Column(
              children: [
                const Text(
                  'Всего не оплачено',
                  style: TextStyle(color: CupertinoColors.systemGrey),
                ),
                const SizedBox(height: 4),
                Text(
                  formatMoney(total),
                  style: const TextStyle(
                    fontSize: 28,
                    fontWeight: FontWeight.w700,
                    color: CupertinoColors.systemRed,
                  ),
                ),
              ],
            ),
          ),
          for (final entry in byClient.entries)
            LiquidSection(
              header: Text(
                '${entry.value.first.clientName} · '
                '${formatMoney(entry.value.fold<int>(0, (s, d) => s + d.debtKopecks))}',
              ),
              children: [
                for (final d in entry.value)
                  CupertinoListTile(
                    padding: const EdgeInsets.symmetric(
                      horizontal: 16,
                      vertical: 12,
                    ),
                    title: Row(
                      children: [
                        PlateBadge(d.plate, small: true),
                        const SizedBox(width: 8),
                        Text(dayTitle(d.completedAt)),
                      ],
                    ),
                    subtitle: Text(
                      'Заказ ${formatMoney(d.totalKopecks)} · '
                      'оплачено ${formatMoney(d.paidKopecks)}',
                    ),
                    additionalInfo: Text(
                      formatMoney(d.debtKopecks),
                      style: const TextStyle(
                        fontWeight: FontWeight.w700,
                        color: CupertinoColors.systemRed,
                      ),
                    ),
                    trailing: const CupertinoListTileChevron(),
                    onTap: () =>
                        openPage(context, OrderDetailsPage(orderId: d.orderId)),
                  ),
              ],
            ),
        ],
        if (overpaid.isNotEmpty)
          LiquidSection(
            header: const Text('Переплаты: проверьте двойную оплату'),
            children: [
              for (final d in overpaid)
                CupertinoListTile(
                  title: Text('${d.clientName} · ${d.plate}'),
                  additionalInfo: Text(
                    formatMoney(d.paidKopecks - d.totalKopecks),
                  ),
                  trailing: const CupertinoListTileChevron(),
                  onTap: () =>
                      openPage(context, OrderDetailsPage(orderId: d.orderId)),
                ),
            ],
          ),
      ],
    );
  }
}
