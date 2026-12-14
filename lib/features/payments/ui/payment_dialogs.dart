import 'package:cupertino_ui/cupertino_ui.dart';

import '../../../core/database/app_database.dart';
import '../../../core/utils/money.dart';
import '../payment_ext.dart';

typedef PaymentInput = ({int amountKopecks, PaymentMethod method});

/// Как клиент заплатил за только что проведённый заказ.
/// Возвращает null, если клиент заплатит позже (заказ остаётся в долгах).
Future<PaymentMethod?> askHowPaid(BuildContext context, int debtKopecks) =>
    showCupertinoModalPopup<PaymentMethod>(
      context: context,
      builder: (ctx) => CupertinoActionSheet(
        title: Text('К оплате: ${formatMoney(debtKopecks)}'),
        message: const Text('Как клиент оплатил заказ?'),
        actions: [
          for (final m in const [
            PaymentMethod.cash,
            PaymentMethod.card,
            PaymentMethod.transfer,
          ])
            CupertinoActionSheetAction(
              onPressed: () => Navigator.pop(ctx, m),
              child: Text(m.title),
            ),
        ],
        cancelButton: CupertinoActionSheetAction(
          onPressed: () => Navigator.pop(ctx),
          child: const Text('Оплатит позже (в долг)'),
        ),
      ),
    );

/// Сумма и способ оплаты. По умолчанию подставлен весь остаток.
Future<PaymentInput?> askPayment(
  BuildContext context, {
  required int debtKopecks,
}) => showCupertinoDialog<PaymentInput>(
  context: context,
  builder: (_) => _PaymentDialog(debtKopecks: debtKopecks),
);

class _PaymentDialog extends StatefulWidget {
  const _PaymentDialog({required this.debtKopecks});

  final int debtKopecks;

  @override
  State<_PaymentDialog> createState() => _PaymentDialogState();
}

class _PaymentDialogState extends State<_PaymentDialog> {
  late final TextEditingController _amount = TextEditingController(
    text: kopecksToInput(widget.debtKopecks),
  );
  PaymentMethod _method = PaymentMethod.cash;
  String? _error;

  @override
  void dispose() {
    _amount.dispose();
    super.dispose();
  }

  void _submit() {
    final text = _amount.text.trim();
    if (!isMoneyInputValid(text)) {
      setState(() => _error = 'Введите сумму, например 1500 или 1500,50.');
      return;
    }
    final kopecks = parseMoney(text);
    if (kopecks <= 0) {
      setState(() => _error = 'Сумма должна быть больше нуля.');
      return;
    }
    if (kopecks > widget.debtKopecks) {
      setState(
        () => _error =
            'Сумма больше остатка (${formatMoney(widget.debtKopecks)}).',
      );
      return;
    }
    Navigator.of(context).pop((amountKopecks: kopecks, method: _method));
  }

  @override
  Widget build(BuildContext context) => CupertinoAlertDialog(
    title: const Text('Принять оплату'),
    content: Column(
      children: [
        const SizedBox(height: 8),
        Text(
          'Остаток к оплате: ${formatMoney(widget.debtKopecks)}',
          style: const TextStyle(fontSize: 13),
        ),
        const SizedBox(height: 12),
        CupertinoTextField(
          controller: _amount,
          autofocus: true,
          placeholder: 'Сумма, ₽',
          keyboardType: const TextInputType.numberWithOptions(decimal: true),
          onSubmitted: (_) => _submit(),
        ),
        const SizedBox(height: 12),
        CupertinoSlidingSegmentedControl<PaymentMethod>(
          groupValue: _method,
          children: const {
            PaymentMethod.cash: Text(
              'Наличные',
              style: TextStyle(fontSize: 12),
            ),
            PaymentMethod.card: Text('Карта', style: TextStyle(fontSize: 12)),
            PaymentMethod.transfer: Text(
              'Перевод',
              style: TextStyle(fontSize: 12),
            ),
          },
          onValueChanged: (v) {
            if (v != null) setState(() => _method = v);
          },
        ),
        if (_error != null)
          Padding(
            padding: const EdgeInsets.only(top: 8),
            child: Text(
              _error!,
              style: const TextStyle(
                fontSize: 13,
                color: CupertinoColors.systemRed,
              ),
            ),
          ),
      ],
    ),
    actions: [
      CupertinoDialogAction(
        onPressed: () => Navigator.of(context).pop(),
        child: const Text('Отмена'),
      ),
      CupertinoDialogAction(
        isDefaultAction: true,
        onPressed: _submit,
        child: const Text('Принять'),
      ),
    ],
  );
}
