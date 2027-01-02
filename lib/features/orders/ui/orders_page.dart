import 'package:cupertino_ui/cupertino_ui.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import '../../../core/database/app_database.dart';
import '../../../core/utils/dates.dart';
import '../../../core/utils/money.dart';
import '../../../core/utils/plate.dart';
import '../../../core/widgets/plate_badge.dart';
import '../../../core/widgets/ui_kit.dart';
import '../../inventory/ui/inventory_widgets.dart' show SummaryCard;
import '../data/orders_repository.dart';
import '../order_ext.dart';
import '../providers.dart';
import 'new_order_page.dart';
import 'order_details_page.dart';
import 'order_widgets.dart';
import '../../payments/providers.dart';
import '../../backup/ui/backup_reminder.dart';
import '../../../core/widgets/safe_action.dart';

class OrdersPage extends ConsumerStatefulWidget {
  const OrdersPage({super.key});

  @override
  ConsumerState<OrdersPage> createState() => _OrdersPageState();
}

class _OrdersPageState extends ConsumerState<OrdersPage> {
  static const _pageSize = 100;

  String _query = '';

  int _tab = 0; // 0 все, 1 в работе, 2 проведены (порядок как у OrderStatus)
  int _completedLimit = _pageSize; // сколько проведённых заказов загружено
  List<OrderListItem>? _lastRecent; // чтобы список не мигал при «Показать ещё»
  Map<String, int> _debts = const {}; // остаток долга по id заказа

  bool _isDraft(OrderListItem i) => i.order.status == OrderStatus.draft;

  bool _match(OrderListItem i) {
    final tabOk = _tab == 0 || i.order.status == OrderStatus.values[_tab - 1];
    final q = _query.trim().toLowerCase();
    return tabOk &&
        (q.isEmpty ||
            i.client.name.toLowerCase().contains(q) ||
            i.vehicle.plate.contains(normalizePlate(q)));
  }

  /// Нажали на карточку: включаем фильтр, нажали ещё раз: выключаем.
  void _toggleTab(int t) => setState(() => _tab = _tab == t ? 0 : t);

  void _add() => openPage(context, const NewOrderPage(), modal: true);

  @override
  Widget build(BuildContext context) {
    final searching = _query.trim().isNotEmpty;
    _debts = ref.watch(orderDebtsProvider);

    // Сводка и обычный список: «В работе» и последние проведённые.
    final recent =
        ref.watch(ordersRecentProvider(_completedLimit)).value ?? _lastRecent;
    _lastRecent = recent;
    if (recent == null) {
      return const LargeTitlePage(title: 'Заказы', children: [Loading()]);
    }

    // Поиск ходит по всей истории. Пока она грузится, ищем среди последних.
    final history = searching
        ? ref.watch(ordersSearchProvider(_query.trim())).value
        : null;

    // Сводка считается по последним заказам, поэтому не прыгает при поиске.
    final now = DateTime.now();
    final draftCount = recent.where(_isDraft).length;
    final today = recent
        .where((i) => !_isDraft(i) && isSameDay(i.order.completionDate, now))
        .toList();
    final revenue = today.fold<int>(0, (s, i) => s + i.order.totalKopecks);

    // Раскладываем: сверху «В работе», ниже проведённые по дням.
    final items = (history ?? recent).where(_match).toList();
    final active = items.where(_isDraft).toList();
    final done = items.where((i) => !_isDraft(i)).toList()
      ..sort(
        (a, b) => b.order.completionDate.compareTo(a.order.completionDate),
      );
    final byDay = <String, List<OrderListItem>>{};
    for (final i in done) {
      byDay.putIfAbsent(dayTitle(i.order.completionDate), () => []).add(i);
    }

    // Если загружено ровно столько, сколько просили, старые заказы ещё есть.
    final hasMore =
        !searching &&
        recent.where((i) => !_isDraft(i)).length >= _completedLimit;

    return LargeTitlePage(
      title: 'Заказы',
      onAdd: _add,
      children: [
        if (recent.isEmpty)
          EmptyState(
            icon: CupertinoIcons.doc_text,
            text: 'Заказов пока нет',
            button: 'Создать заказ',
            onPressed: _add,
          )
        else ...[
          const BackupReminder(),
          SearchField(
            'Имя клиента или госномер',
            (v) => setState(() => _query = v),
          ),
          Segments<int>(
            value: _tab,
            items: const {0: 'Все', 1: 'В работе', 2: 'Проведены'},
            onChanged: (v) => setState(() => _tab = v),
          ),
          // ── Две карточки сводки ──
          Padding(
            padding: const EdgeInsets.fromLTRB(12, 8, 12, 4),
            child: Row(
              children: [
                Expanded(
                  child: Padding(
                    padding: const EdgeInsets.symmetric(horizontal: 4),
                    child: SummaryCard(
                      value: '$draftCount',
                      label: 'В работе',
                      color: CupertinoColors.systemOrange,
                      selected: _tab == 1,
                      onTap: () => _toggleTab(1),
                    ),
                  ),
                ),
                Expanded(
                  child: Padding(
                    padding: const EdgeInsets.symmetric(horizontal: 4),
                    child: SummaryCard(
                      value: formatRub(revenue),
                      label: 'Сегодня, заказов: ${today.length}',
                      color: CupertinoColors.systemGreen,
                      selected: _tab == 2,
                      onTap: () => _toggleTab(2),
                    ),
                  ),
                ),
              ],
            ),
          ),
          if (items.isEmpty)
            const EmptyState(
              icon: CupertinoIcons.search,
              text: 'Ничего не найдено',
            ),
          if (active.isNotEmpty)
            LiquidSection(
              header: const Text('В работе'),
              children: [for (final i in active) _tile(i)],
            ),
          for (final e in byDay.entries)
            LiquidSection(
              header: Text(
                '${e.key} · ${formatRub(e.value.fold<int>(0, (s, i) => s + i.order.totalKopecks))}',
              ),
              children: [for (final i in e.value) _tile(i)],
            ),
          if (active.isNotEmpty)
            const Hint('Свайп влево по заказу «В работе»: удалить.'),
          if (hasMore)
            CupertinoButton(
              onPressed: () => setState(() => _completedLimit += _pageSize),
              child: const Text('Показать ещё'),
            ),
        ],
      ],
    );
  }

  Future<void> _deleteDraft(OrderListItem i) async {
    final ok = await confirm(
      context,
      'Удалить заказ?',
      '${i.vehicle.plate} · ${i.client.name}',
    );
    if (!ok || !mounted) return;
    await runSafely(
      context,
      () => ref.read(ordersRepositoryProvider).softDeleteOrder(i.order.id),
      title: 'Нельзя удалить',
    );
  }

  /// Одна строка заказа. Заказы «В работе» можно удалить свайпом.
  Widget _tile(OrderListItem i) {
    final o = i.order;
    final v = i.vehicle;
    final draft = _isDraft(i);
    final when = draft
        ? '${dayTitle(o.createdAt)}, ${formatTime(o.createdAt)}'
        : formatTime(o.completionDate);
    final hasSum = o.totalKopecks > 0;

    final tile = CupertinoListTile(
      padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 12),
      title: Row(
        children: [
          PlateBadge(v.plate, small: true),
          const SizedBox(width: 8),
          Expanded(child: Text(i.client.name, overflow: TextOverflow.ellipsis)),
        ],
      ),
      subtitle: Padding(
        padding: const EdgeInsets.only(top: 4),
        child: Text('${v.brand} ${v.model} · $when'),
      ),
      additionalInfo: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.end,
        children: [
          Text(
            hasSum ? formatMoney(o.totalKopecks) : 'Пусто',
            style: TextStyle(
              fontWeight: FontWeight.w700,
              color: hasSum
                  ? CupertinoColors.label.resolveFrom(context)
                  : CupertinoColors.systemGrey,
            ),
          ),
          if (draft) ...[const SizedBox(height: 4), OrderStatusPill(o.status)],
          if (!draft && (_debts[o.id] ?? 0) > 0) ...[
            const SizedBox(height: 4),
            Text(
              'Долг ${formatMoney(_debts[o.id]!)}',
              style: const TextStyle(
                fontSize: 12,
                fontWeight: FontWeight.w600,
                color: CupertinoColors.systemRed,
              ),
            ),
          ],
        ],
      ),
      trailing: const CupertinoListTileChevron(),
      onTap: () => openPage(context, OrderDetailsPage(orderId: o.id)),
    );

    if (!draft) return tile;

    return Dismissible(
      key: ValueKey(o.id),
      direction: DismissDirection.endToStart,
      background: Container(
        color: CupertinoColors.systemRed,
        alignment: Alignment.centerRight,
        padding: const EdgeInsets.only(right: 20),
        child: const Icon(CupertinoIcons.delete, color: CupertinoColors.white),
      ),
      confirmDismiss: (_) async {
        await _deleteDraft(i);
        // false: строку уберёт сам список, когда обновится база.
        return false;
      },
      child: tile,
    );
  }
}
