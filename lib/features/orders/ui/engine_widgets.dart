import 'package:cupertino_ui/cupertino_ui.dart';

import '../../../core/database/app_database.dart';
import '../../../core/utils/money.dart';
import '../../../core/widgets/glass.dart';

const _decimal = TextInputType.numberWithOptions(decimal: true);

/// Цвет остатка: красный, если закончился; оранжевый, если ниже минимума.
Color engineLeftColor(Product p, int left) => left <= 0
    ? CupertinoColors.systemRed
    : (p.minStockMilli > 0 && left <= p.minStockMilli
          ? CupertinoColors.systemOrange
          : CupertinoColors.systemGreen);

/// Подпись «Останется на складе: …».
class EngineLeftText extends StatelessWidget {
  const EngineLeftText(this.product, this.left, {super.key, this.extra = ''});

  final Product product;
  final int left;
  final String extra;

  @override
  Widget build(BuildContext context) => Text(
    left < 0
        ? 'Больше, чем на складе'
        : 'Останется на складе: ${formatQty(left)} ${product.unit}$extra',
    style: TextStyle(
      fontSize: 14,
      color: left < 0
          ? CupertinoColors.systemRed
          : engineLeftColor(product, left),
    ),
  );
}

/// Круглая кнопка «+» или «−». Если [onTap] == null, она серая и неактивна.
class EngineRoundButton extends StatelessWidget {
  const EngineRoundButton(
    this.icon,
    this.onTap, {
    super.key,
    this.minus = false,
  });

  final IconData icon;
  final VoidCallback? onTap;
  final bool minus;

  @override
  Widget build(BuildContext context) {
    final primary = CupertinoTheme.of(context).primaryColor;
    final tap = onTap;
    final active = tap != null;
    final box = Container(
      width: 36,
      height: 36,
      decoration: BoxDecoration(
        shape: BoxShape.circle,
        gradient: active && !minus ? softGradient(primary) : null,
        color: !active
            ? CupertinoColors.systemGrey5.resolveFrom(context)
            : (minus ? CupertinoColors.systemRed.withAlpha(30) : null),
      ),
      child: Icon(
        icon,
        size: 20,
        color: !active
            ? CupertinoColors.systemGrey3.resolveFrom(context)
            : (minus ? CupertinoColors.systemRed : CupertinoColors.white),
      ),
    );
    return tap == null ? box : Pressable(onTap: tap, child: box);
  }
}

/// «[−] 4,5 [+]»: шаг [step], выше [max] подняться нельзя.
class EngineQtyControl extends StatelessWidget {
  const EngineQtyControl({
    super.key,
    required this.controller,
    required this.step,
    required this.max,
    this.width = 84,
  });

  final TextEditingController controller;
  final int step;
  final int Function() max;
  final double width;

  void _set(int milli) => controller.text = milli <= 0 ? '' : formatQty(milli);

  @override
  Widget build(BuildContext context) => ListenableBuilder(
    listenable: controller,
    builder: (_, _) {
      final q = parseQty(controller.text);
      return Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          EngineRoundButton(
            CupertinoIcons.minus,
            q > 0 ? () => _set(q - step < 0 ? 0 : q - step) : null,
            minus: true,
          ),
          SizedBox(
            width: width,
            child: CupertinoTextField(
              controller: controller,
              placeholder: '0',
              textAlign: TextAlign.center,
              decoration: null,
              keyboardType: _decimal,
              style: const TextStyle(fontSize: 17, fontWeight: FontWeight.w700),
            ),
          ),
          EngineRoundButton(
            CupertinoIcons.add,
            q + step <= max() ? () => _set(q + step) : null,
          ),
        ],
      );
    },
  );
}

/// Поле цены работы или пометка «уже в заказе».
class EnginePriceField extends StatelessWidget {
  const EnginePriceField({
    super.key,
    required this.workInOrder,
    required this.controller,
  });

  final bool workInOrder;
  final TextEditingController controller;

  @override
  Widget build(BuildContext context) => workInOrder
      ? const Text(
          'уже в заказе',
          style: TextStyle(color: CupertinoColors.systemGrey),
        )
      : SizedBox(
          width: 110,
          child: CupertinoTextField(
            controller: controller,
            placeholder: 'Цена',
            suffix: const Padding(
              padding: EdgeInsets.only(right: 4),
              child: Text(
                '₽',
                style: TextStyle(color: CupertinoColors.systemGrey),
              ),
            ),
            textAlign: TextAlign.right,
            decoration: null,
            keyboardType: _decimal,
          ),
        );
}

/// Капсула «Масляный | Воздушный | Салонный» на всю ширину.
class EngineVariantBar extends StatelessWidget {
  const EngineVariantBar({
    super.key,
    required this.labels,
    required this.isOn,
    required this.onToggle,
  });

  final List<String> labels;
  final bool Function(int index) isOn;
  final void Function(int index) onToggle;

  @override
  Widget build(BuildContext context) {
    final primary = CupertinoTheme.of(context).primaryColor;
    final track = CupertinoColors.tertiarySystemFill.resolveFrom(context);
    final text = CupertinoColors.label.resolveFrom(context);
    final line = CupertinoColors.separator.resolveFrom(context);
    final n = labels.length;
    bool on(int i) => isOn(i);

    return Padding(
      padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 8),
      child: Container(
        height: 44,
        padding: const EdgeInsets.all(3),
        decoration: BoxDecoration(
          color: track,
          borderRadius: BorderRadius.circular(22),
        ),
        child: Row(
          children: [
            for (var i = 0; i < n; i++)
              Expanded(
                child: Stack(
                  alignment: Alignment.center,
                  children: [
                    GestureDetector(
                      behavior: HitTestBehavior.opaque,
                      onTap: () => onToggle(i),
                      child: AnimatedContainer(
                        duration: const Duration(milliseconds: 250),
                        curve: Curves.easeOutCubic,
                        alignment: Alignment.center,
                        decoration: BoxDecoration(
                          color: on(i) ? primary : CupertinoColors.transparent,
                          borderRadius: BorderRadius.circular(19),
                          boxShadow: on(i)
                              ? [
                                  BoxShadow(
                                    color: primary.withAlpha(80),
                                    blurRadius: 8,
                                    offset: const Offset(0, 2),
                                  ),
                                ]
                              : const [],
                        ),
                        child: Padding(
                          padding: const EdgeInsets.symmetric(horizontal: 4),
                          child: FittedBox(
                            fit: BoxFit.scaleDown,
                            child: AnimatedDefaultTextStyle(
                              duration: const Duration(milliseconds: 200),
                              style: TextStyle(
                                fontSize: 14,
                                fontWeight: on(i)
                                    ? FontWeight.w700
                                    : FontWeight.w500,
                                color: on(i) ? CupertinoColors.white : text,
                              ),
                              child: Text(
                                labels[i],
                                maxLines: 1,
                                softWrap: false,
                              ),
                            ),
                          ),
                        ),
                      ),
                    ),
                    if (i < n - 1)
                      Align(
                        alignment: Alignment.centerRight,
                        child: IgnorePointer(
                          child: AnimatedOpacity(
                            duration: const Duration(milliseconds: 200),
                            opacity: (on(i) || on(i + 1)) ? 0 : 1,
                            child: Container(width: 1, height: 18, color: line),
                          ),
                        ),
                      ),
                  ],
                ),
              ),
          ],
        ),
      ),
    );
  }
}

/// Строка фильтра: название, остаток, «−» и цена работы.
class EngineFilterTile extends StatelessWidget {
  const EngineFilterTile({
    super.key,
    required this.title,
    required this.product,
    required this.left,
    required this.workInOrder,
    required this.priceController,
    required this.onChange,
    required this.onRemove,
  });

  final String title;
  final Product product;
  final int left;
  final bool workInOrder;
  final TextEditingController priceController;
  final VoidCallback onChange;
  final VoidCallback onRemove;

  @override
  Widget build(BuildContext context) => Padding(
    padding: const EdgeInsets.fromLTRB(16, 10, 12, 10),
    child: Column(
      children: [
        Row(
          children: [
            Expanded(
              child: GestureDetector(
                behavior: HitTestBehavior.opaque,
                onTap: onChange,
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      product.name,
                      style: const TextStyle(fontWeight: FontWeight.w600),
                    ),
                    const SizedBox(height: 2),
                    EngineLeftText(product, left),
                  ],
                ),
              ),
            ),
            EngineRoundButton(CupertinoIcons.minus, onRemove, minus: true),
          ],
        ),
        const SizedBox(height: 8),
        Row(
          children: [
            Expanded(
              child: Text(
                title,
                style: const TextStyle(
                  fontSize: 14,
                  color: CupertinoColors.systemGrey,
                ),
              ),
            ),
            EnginePriceField(
              workInOrder: workInOrder,
              controller: priceController,
            ),
          ],
        ),
      ],
    ),
  );
}

/// Строка другого товара: название, остаток, количество, удаление.
class EngineExtraTile extends StatelessWidget {
  const EngineExtraTile({
    super.key,
    required this.product,
    required this.qty,
    required this.left,
    required this.max,
    required this.onRemove,
  });

  final Product product;
  final TextEditingController qty;

  /// Сколько останется на складе (пересчитывается при вводе количества).
  final int Function() left;

  /// Максимум для этой строки (её собственное количество не считается).
  final int Function() max;
  final VoidCallback onRemove;

  @override
  Widget build(BuildContext context) => Padding(
    padding: const EdgeInsets.fromLTRB(8, 10, 12, 10),
    child: Row(
      children: [
        CupertinoButton(
          padding: const EdgeInsets.all(6),
          minimumSize: Size.zero,
          onPressed: onRemove,
          child: const Icon(
            CupertinoIcons.minus_circle_fill,
            color: CupertinoColors.systemRed,
            size: 22,
          ),
        ),
        Expanded(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(
                product.name,
                style: const TextStyle(fontWeight: FontWeight.w600),
              ),
              const SizedBox(height: 2),
              ListenableBuilder(
                listenable: qty,
                builder: (_, _) => EngineLeftText(product, left()),
              ),
            ],
          ),
        ),
        // Жидкости и штучные товары: шаг 1.
        EngineQtyControl(controller: qty, step: 1000, max: max, width: 56),
      ],
    ),
  );
}

/// Строка-кнопка «+ …» в конце блока.
class EngineAddTile extends StatelessWidget {
  const EngineAddTile(this.label, this.onTap, {super.key});

  final String label;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final primary = CupertinoTheme.of(context).primaryColor;
    return CupertinoListTile(
      leading: Icon(CupertinoIcons.add_circled_solid, color: primary),
      title: Text(
        label,
        style: TextStyle(color: primary, fontWeight: FontWeight.w600),
      ),
      onTap: onTap,
    );
  }
}
