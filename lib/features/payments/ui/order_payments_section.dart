import 'package:cupertino_ui/cupertino_ui.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../core/database/app_database.dart';
import '../../../core/utils/dates.dart';
import '../../../core/utils/money.dart';
import '../../../core/widgets/safe_action.dart';
import '../../../core/widgets/ui_kit.dart';
import '../payment_ext.dart';
import '../providers.dart';
import 'payment_dialogs.dart';

/// Блок «Оплата» на экране заказа: сколько оплачено, остаток, список оплат.
class OrderPaymentsSection extends ConsumerWidget {
  const OrderPaymentsSection({
    super.key,
    required this.orderId,
    required this.totalKopecks,
    required this.completed,
  });

  final String orderId;
  final int totalKopecks;
  final bool completed;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final payments =
        ref.watch(orderPaymentsProvider(orderId)).value ?? const <Payment>[];
    // У заказа «В работе» без оплат блок не нужен.
    if (!completed && payments.isEmpty) return const SizedBox.shrink();

    final repo = ref.read(paymentsRepositoryProvider);
    final paid = payments.fold<int>(0, (s, p) => s + p.amountKopecks);
    final debt = totalKopecks - paid;

    return LiquidSection(
      header: const Text('Оплата'),
      footer: payments.isEmpty
          ? null
          : const Text(
              'Свайп влево по оплате: убрать, если записана по ошибке.',
            ),
      children: [
        CupertinoListTile(
          title: const Text('Оплачено'),
          additionalInfo: Text(
            formatMoney(paid),
            style: const TextStyle(fontWeight: FontWeight.w700),
          ),
        ),
        if (completed)
          CupertinoListTile(
            leading: Icon(
              debt > 0
                  ? CupertinoIcons.exclamationmark_circle
                  : CupertinoIcons.checkmark_circle,
              color: debt > 0
                  ? CupertinoColors.systemRed
                  : CupertinoColors.systemGreen,
            ),
            title: Text(
              debt > 0
                  ? 'Остаток к оплате'
                  : debt == 0
                  ? 'Оплачен полностью'
                  : 'Переплата',
            ),
            additionalInfo: debt == 0
                ? null
                : Text(
                    formatMoney(debt.abs()),
                    style: TextStyle(
                      fontWeight: FontWeight.w700,
                      color: debt > 0
                          ? CupertinoColors.systemRed
                          : CupertinoColors.systemOrange,
                    ),
                  ),
          ),
        for (final p in payments)
          Dismissible(
            key: ValueKey(p.id),
            direction: DismissDirection.endToStart,
            background: Container(
              color: CupertinoColors.systemRed,
              alignment: Alignment.centerRight,
              padding: const EdgeInsets.only(right: 20),
              child: const Icon(
                CupertinoIcons.delete,
                color: CupertinoColors.white,
              ),
            ),
            confirmDismiss: (_) => confirm(
              context,
              'Убрать оплату?',
              '${p.method.title} · ${formatMoney(p.amountKopecks)}',
              action: 'Убрать',
              destructive: true,
            ),
            onDismissed: (_) => runSafely(context, () => repo.removePayment(p)),
            child: CupertinoListTile(
              leading: Icon(p.method.icon),
              title: Text(p.method.title),
              subtitle: Text(
                '${dayTitle(p.createdAt)}, ${formatTime(p.createdAt)}'
                '${p.note == null ? '' : '\n${p.note}'}',
              ),
              additionalInfo: Text(
                formatMoney(p.amountKopecks),
                style: const TextStyle(fontWeight: FontWeight.w700),
              ),
            ),
          ),
        if (completed && debt > 0)
          CupertinoListTile(
            leading: const Icon(CupertinoIcons.plus_circle),
            title: const Text('Принять оплату'),
            trailing: const CupertinoListTileChevron(),
            onTap: () async {
              final input = await askPayment(context, debtKopecks: debt);
              if (input == null || !context.mounted) return;
              await runSafely(
                context,
                () =>
                    repo.addPayment(orderId, input.amountKopecks, input.method),
                title: 'Не удалось записать оплату',
              );
            },
          ),
      ],
    );
  }
}
