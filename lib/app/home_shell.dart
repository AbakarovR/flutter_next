import 'package:cupertino_ui/cupertino_ui.dart';
import 'package:flutter/services.dart';

import '../core/widgets/glass.dart';
import '../core/widgets/ui_kit.dart';
import '../features/clients/ui/clients_page.dart';
import '../features/inventory/ui/inventory_page.dart';
import '../features/orders/ui/new_order_page.dart';
import '../features/orders/ui/orders_page.dart';
import '../features/reports/ui/reports_page.dart';
import '../features/reports/ui/sale_picker_page.dart';

// Обычная иконка, залитая иконка (для выбранной) и подпись.
const _items = <(IconData, IconData, String)>[
  (CupertinoIcons.doc_text, CupertinoIcons.doc_text_fill, 'Заказы'),
  (CupertinoIcons.person_2, CupertinoIcons.person_2_fill, 'Клиенты'),
  (CupertinoIcons.cube_box, CupertinoIcons.cube_box_fill, 'Склад'),
  (CupertinoIcons.cart, CupertinoIcons.cart_fill, 'Продажи'),
  (CupertinoIcons.chart_bar, CupertinoIcons.chart_bar_fill, 'Отчёт'),
];

const _digits = [
  LogicalKeyboardKey.digit1,
  LogicalKeyboardKey.digit2,
  LogicalKeyboardKey.digit3,
  LogicalKeyboardKey.digit4,
  LogicalKeyboardKey.digit5,
];

/// Считает, сколько экранов открыто в одной вкладке.
/// 1 = только корневой список, больше = мы зашли вглубь.
class _DepthObserver extends NavigatorObserver {
  final depth = ValueNotifier<int>(0);
  int _n = 0;

  void _publish() =>
      WidgetsBinding.instance.addPostFrameCallback((_) => depth.value = _n);

  @override
  void didPush(Route<dynamic> route, Route<dynamic>? previousRoute) {
    _n++;
    _publish();
  }

  @override
  void didPop(Route<dynamic> route, Route<dynamic>? previousRoute) {
    _n--;
    _publish();
  }

  @override
  void didRemove(Route<dynamic> route, Route<dynamic>? previousRoute) {
    _n--;
    _publish();
  }
}

class HomeShell extends StatefulWidget {
  const HomeShell({super.key});

  @override
  State<HomeShell> createState() => _HomeShellState();
}

class _HomeShellState extends State<HomeShell> {
  static const _barHeight = 72.0;

  int _index = 0;
  final _focus = FocusNode();
  final _observers = List.generate(5, (_) => _DepthObserver());
  final _tabs = List<Widget?>.filled(5, null);
  final _navKeys = List.generate(5, (_) => GlobalKey<NavigatorState>());

  @override
  void dispose() {
    _focus.dispose();
    for (final o in _observers) {
      o.depth.dispose();
    }
    super.dispose();
  }

  void _select(int i) {
    if (i == _index) {
      _navKeys[i].currentState?.popUntil((route) => route.isFirst);
      return;
    }
    // Убираем фокус с полей скрываемой вкладки.
    _focus.requestFocus();
    _tab(i);
    setState(() => _index = i);
  }

  void _back() => _navKeys[_index].currentState?.maybePop();

  void _newOrder() {
    if (_index != 0) _select(0);
    // Не открываем второй экран поверх уже открытого.
    if (_observers[0].depth.value > 1) return;
    _navKeys[0].currentState?.push(
      quickPageRoute<void>(const NewOrderPage(), modal: true),
    );
  }

  Widget _tab(int i) => _tabs[i] ??= CupertinoTabView(
    navigatorKey: _navKeys[i],
    navigatorObservers: [_observers[i]],
    builder: (_) => _page(i),
  );

  Widget _page(int i) => switch (i) {
    0 => const OrdersPage(),
    1 => const ClientsPage(),
    2 => const InventoryPage(),
    3 => const SalePickerPage(isTab: true),
    _ => const ReportsPage(),
  };

  @override
  Widget build(BuildContext context) {
    final mq = MediaQuery.of(context);
    final safeBottom = mq.padding.bottom;
    // Высота отсекает телефон, повёрнутый боком.
    final wide = mq.size.width >= 900 && mq.size.height >= 500;
    _tab(_index);

    return CallbackShortcuts(
      bindings: {
        for (var i = 0; i < _digits.length; i++)
          SingleActivator(_digits[i], control: true): () => _select(i),
        const SingleActivator(
          LogicalKeyboardKey.keyN,
          control: true,
          includeRepeats: false,
        ): _newOrder,
        const SingleActivator(LogicalKeyboardKey.escape, includeRepeats: false):
            _back,
      },
      child: Focus(
        focusNode: _focus,
        autofocus: true,
        child: Stack(
          fit: StackFit.expand,
          children: [
            const LiquidBackdrop(),
            ValueListenableBuilder<int>(
              valueListenable: _observers[_index].depth,
              builder: (context, depth, _) {
                // Нижняя панель: только в узком окне, на корневых списках
                // и пока закрыта клавиатура.
                final keyboardOpen = mq.viewInsets.bottom > 0;
                final showBar = !wide && depth <= 1 && !keyboardOpen;
                final space = showBar
                    ? _barHeight + 12 + safeBottom + 8
                    : safeBottom;

                return Stack(
                  fit: StackFit.expand,
                  children: [
                    Row(
                      crossAxisAlignment: CrossAxisAlignment.stretch,
                      children: [
                        if (wide) _SideBar(index: _index, onTap: _select),
                        Expanded(child: _content(mq, depth, space)),
                      ],
                    ),
                    if (showBar)
                      Positioned(
                        left: 0,
                        right: 0,
                        bottom: safeBottom + 12,
                        child: Align(
                          heightFactor: 1,
                          child: ConstrainedBox(
                            constraints: const BoxConstraints(maxWidth: 480),
                            child: Padding(
                              padding: const EdgeInsets.symmetric(
                                horizontal: 20,
                              ),
                              child: _FloatingTabBar(
                                index: _index,
                                height: _barHeight,
                                onTap: _select,
                              ),
                            ),
                          ),
                        ),
                      ),
                  ],
                );
              },
            ),
          ],
        ),
      ),
    );
  }

  Widget _content(MediaQueryData mq, int depth, double space) => PopScope(
    canPop: _index == 0 || depth > 1,
    onPopInvokedWithResult: (didPop, _) {
      // Внутри открытого экрана «назад» обрабатывает NavigatorPopHandler,
      // здесь только корни вкладок.
      if (!didPop && depth <= 1 && _index != 0) {
        setState(() => _index = 0);
      }
    },
    child: NavigatorPopHandler(
      enabled: depth > 1,
      onPopWithResult: (result) => _back(),
      child: MediaQuery(
        data: mq.copyWith(padding: mq.padding.copyWith(bottom: space)),
        child: Center(
          child: ConstrainedBox(
            constraints: const BoxConstraints(maxWidth: 820),
            // IndexedStack хранит вкладки живыми: переключение быстрое.
            child: IndexedStack(
              index: _index,
              children: [
                for (var i = 0; i < 5; i++) _tabs[i] ?? const SizedBox.shrink(),
              ],
            ),
          ),
        ),
      ),
    ),
  );
}

/// Боковое меню для широких окон (ноутбук, планшет).
class _SideBar extends StatelessWidget {
  const _SideBar({required this.index, required this.onTap});

  final int index;
  final ValueChanged<int> onTap;

  @override
  Widget build(BuildContext context) {
    final primary = CupertinoTheme.of(context).primaryColor;
    final idle = CupertinoColors.label.resolveFrom(context);
    final text = CupertinoTheme.of(context).textTheme.textStyle;

    return SafeArea(
      right: false,
      child: Padding(
        padding: const EdgeInsets.all(12),
        child: SizedBox(
          width: 216,
          child: Glass(
            radius: 24,
            child: Padding(
              padding: const EdgeInsets.all(10),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  Padding(
                    padding: const EdgeInsets.fromLTRB(12, 8, 12, 16),
                    child: Text(
                      'OilPro',
                      style: text.copyWith(
                        fontSize: 22,
                        fontWeight: FontWeight.w700,
                      ),
                    ),
                  ),
                  for (var i = 0; i < _items.length; i++)
                    Padding(
                      padding: const EdgeInsets.symmetric(vertical: 2),
                      child: Pressable(
                        onTap: () => onTap(i),
                        child: DecoratedBox(
                          decoration: BoxDecoration(
                            color: i == index ? primary.withAlpha(40) : null,
                            borderRadius: BorderRadius.circular(14),
                          ),
                          child: Padding(
                            padding: const EdgeInsets.all(12),
                            child: Row(
                              children: [
                                Icon(
                                  i == index ? _items[i].$2 : _items[i].$1,
                                  size: 22,
                                  color: i == index ? primary : idle,
                                ),
                                const SizedBox(width: 12),
                                Expanded(
                                  child: Text(
                                    _items[i].$3,
                                    style: text.copyWith(
                                      fontSize: 15,
                                      fontWeight: i == index
                                          ? FontWeight.w700
                                          : FontWeight.w500,
                                      color: i == index ? primary : idle,
                                    ),
                                  ),
                                ),
                              ],
                            ),
                          ),
                        ),
                      ),
                    ),
                  const Spacer(),
                  const Hint(
                    'Ctrl+N: новый заказ\nCtrl+1…5: разделы\nEsc: назад',
                  ),
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }
}

/// Парящая стеклянная панель вкладок.
class _FloatingTabBar extends StatelessWidget {
  const _FloatingTabBar({
    required this.index,
    required this.onTap,
    required this.height,
  });

  final int index;
  final double height;
  final ValueChanged<int> onTap;

  @override
  Widget build(BuildContext context) {
    final primary = CupertinoTheme.of(context).primaryColor;
    final idle = CupertinoColors.systemGrey.resolveFrom(context);
    final n = _items.length;

    return GlassBlur(
      radius: height / 2,
      child: SizedBox(
        height: height,
        child: Stack(
          children: [
            // «Пузырь» под выбранной вкладкой плавно переезжает.
            AnimatedAlign(
              duration: const Duration(milliseconds: 180),
              curve: Curves.easeOut,
              alignment: Alignment(-1 + 2 * index / (n - 1), 0),
              child: FractionallySizedBox(
                widthFactor: 1 / n,
                heightFactor: 1,
                child: Padding(
                  padding: const EdgeInsets.all(6),
                  child: DecoratedBox(
                    decoration: BoxDecoration(
                      color: primary.withAlpha(40),
                      borderRadius: BorderRadius.circular(height / 2 - 6),
                      border: Border.all(color: primary.withAlpha(50)),
                    ),
                  ),
                ),
              ),
            ),
            Row(
              children: [
                for (var i = 0; i < n; i++)
                  Expanded(
                    child: Pressable(
                      onTap: () => onTap(i),
                      hoverScale: 1.01,
                      pressScale: 0.98,
                      child: Column(
                        mainAxisAlignment: MainAxisAlignment.center,
                        children: [
                          AnimatedScale(
                            scale: i == index ? 1.04 : 1,
                            duration: const Duration(milliseconds: 160),
                            curve: Curves.easeOut,
                            child: Icon(
                              i == index ? _items[i].$2 : _items[i].$1,
                              size: 26,
                              color: i == index ? primary : idle,
                            ),
                          ),
                          const SizedBox(height: 3),
                          Text(
                            _items[i].$3,
                            maxLines: 1,
                            softWrap: false,
                            style: TextStyle(
                              fontSize: 11,
                              fontWeight: i == index
                                  ? FontWeight.w700
                                  : FontWeight.w500,
                              color: i == index ? primary : idle,
                            ),
                          ),
                        ],
                      ),
                    ),
                  ),
              ],
            ),
          ],
        ),
      ),
    );
  }
}
