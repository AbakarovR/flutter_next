import 'package:cupertino_ui/cupertino_ui.dart';
import 'package:file_selector/file_selector.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:printing/printing.dart';
import 'package:share_plus/share_plus.dart';

import '../../../core/database/app_database.dart';
import '../../../core/widgets/safe_action.dart';
import '../../../core/widgets/ui_kit.dart';
import '../../inventory/providers.dart';
import '../../orders/order_ext.dart';
import '../../orders/providers.dart';
import '../../payments/providers.dart';
import '../order_pdf.dart';
import '../shop_profile.dart';
import 'shop_profile_page.dart';

enum _DocAction { save, print, shop }

bool get _isMobile =>
    defaultTargetPlatform == TargetPlatform.android ||
    defaultTargetPlatform == TargetPlatform.iOS;

/// Меню действий с заказ-нарядом: PDF, печать, реквизиты сервиса.
Future<void> showOrderDocumentMenu(
  BuildContext context,
  WidgetRef ref,
  String orderId,
) async {
  final choice = await showCupertinoModalPopup<_DocAction>(
    context: context,
    builder: (ctx) => CupertinoActionSheet(
      title: const Text('Заказ-наряд'),
      actions: [
        CupertinoActionSheetAction(
          onPressed: () => Navigator.pop(ctx, _DocAction.save),
          child: Text(
            kIsWeb || _isMobile
                ? 'Отправить или сохранить PDF'
                : 'Сохранить PDF',
          ),
        ),
        CupertinoActionSheetAction(
          onPressed: () => Navigator.pop(ctx, _DocAction.print),
          child: const Text('Печать'),
        ),
        CupertinoActionSheetAction(
          onPressed: () => Navigator.pop(ctx, _DocAction.shop),
          child: const Text('Реквизиты сервиса'),
        ),
      ],
      cancelButton: CupertinoActionSheetAction(
        onPressed: () => Navigator.pop(ctx),
        child: const Text('Отмена'),
      ),
    ),
  );
  if (choice == null || !context.mounted) return;

  switch (choice) {
    case _DocAction.shop:
      openPage(context, const ShopProfilePage());
    case _DocAction.save:
      await runSafely(
        context,
        () => _savePdf(ref, orderId),
        title: 'Не удалось создать PDF',
      );
    case _DocAction.print:
      await runSafely(
        context,
        () => _printPdf(ref, orderId),
        title: 'Не удалось напечатать',
      );
  }
}

Future<OrderDocument> _loadDocument(WidgetRef ref, String orderId) async {
  final orders = ref.read(ordersRepositoryProvider);
  final data = await orders.watchOrder(orderId).first;
  if (data == null) throw ArgumentError('Заказ не найден.');

  final items = await orders.watchItems(orderId).first;
  final products = {
    for (final p in await ref.read(productsProvider.future)) p.id: p,
  };
  final payments = await ref
      .read(paymentsRepositoryProvider)
      .watchForOrder(orderId)
      .first;
  final shop = await ShopProfileStorage.load();

  final o = data.order;
  final v = data.vehicle;
  return OrderDocument(
    shop: shop,
    // Порядкового номера заказов нет (он конфликтовал бы при синхронизации),
    // поэтому номер это короткий код из идентификатора заказа.
    number: o.id.substring(0, 8).toUpperCase(),
    date: o.completionDate,
    clientName: data.client.name,
    clientPhone: data.client.phone,
    vehicle: '${v.brand} ${v.model}',
    plate: v.plate,
    vin: v.vin,
    mileage: o.mileage,
    totalKopecks: o.totalKopecks,
    paidKopecks: payments.fold<int>(0, (s, p) => s + p.amountKopecks),
    lines: [
      for (final i in items)
        DocLine(
          title: i.title,
          unit: i.kind == ItemKind.work
              ? 'усл.'
              : (products[i.productId]?.unit ?? 'шт.'),
          qtyMilli: i.qtyMilli,
          priceKopecks: i.priceKopecks,
          sumKopecks: i.sumKopecks,
          isWork: i.kind == ItemKind.work,
        ),
    ],
  );
}

String _fileName(OrderDocument d) {
  String two(int n) => n.toString().padLeft(2, '0');
  final plate = d.plate.replaceAll(RegExp(r'[^0-9A-Za-zА-Яа-яЁё-]'), '');
  return 'Заказ-наряд_${plate}_${d.date.year}-${two(d.date.month)}-${two(d.date.day)}.pdf';
}

Future<void> _savePdf(WidgetRef ref, String orderId) async {
  final doc = await _loadDocument(ref, orderId);
  final bytes = await buildOrderPdf(doc);
  final name = _fileName(doc);
  final file = XFile.fromData(bytes, mimeType: 'application/pdf', name: name);

  if (kIsWeb || _isMobile) {
    await SharePlus.instance.share(
      ShareParams(files: [file], title: 'Заказ-наряд'),
    );
  } else {
    final location = await getSaveLocation(
      suggestedName: name,
      confirmButtonText: 'Сохранить',
      acceptedTypeGroups: [
        const XTypeGroup(
          label: 'PDF',
          extensions: ['pdf'],
          mimeTypes: ['application/pdf'],
          uniformTypeIdentifiers: ['com.adobe.pdf'],
        ),
      ],
    );
    if (location == null) return;
    await file.saveTo(location.path);
  }
}

Future<void> _printPdf(WidgetRef ref, String orderId) async {
  final doc = await _loadDocument(ref, orderId);
  final bytes = await buildOrderPdf(doc);
  await Printing.layoutPdf(
    onLayout: (format) async => bytes,
    name: _fileName(doc),
  );
}
