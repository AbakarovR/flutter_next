import 'dart:typed_data';

import 'package:flutter/services.dart' show rootBundle;
import 'package:pdf/pdf.dart';
import 'package:pdf/widgets.dart' as pw;

import '../../core/utils/dates.dart';
import '../../core/utils/money.dart';
import 'shop_profile.dart';

/// Одна строка заказ-наряда.
class DocLine {
  const DocLine({
    required this.title,
    required this.unit,
    required this.qtyMilli,
    required this.priceKopecks,
    required this.sumKopecks,
    required this.isWork,
  });

  final String title;
  final String unit;
  final int qtyMilli;
  final int priceKopecks;
  final int sumKopecks;
  final bool isWork;
}

/// Все данные для печати. Не зависит от базы данных, поэтому документ
/// легко проверить тестом.
class OrderDocument {
  const OrderDocument({
    required this.shop,
    required this.number,
    required this.date,
    required this.clientName,
    required this.vehicle,
    required this.plate,
    required this.mileage,
    required this.lines,
    required this.totalKopecks,
    required this.paidKopecks,
    this.clientPhone,
    this.vin,
  });

  final ShopProfile shop;
  final String number;
  final DateTime date;
  final String clientName;
  final String? clientPhone;
  final String vehicle;
  final String plate;
  final String? vin;
  final int mileage;
  final List<DocLine> lines;
  final int totalKopecks;
  final int paidKopecks;
}

/// Форматы денег и дат содержат неразрывные пробелы: приводим к обычным,
/// чтобы не зависеть от наличия этих символов в шрифте.
String _t(String s) => s.replaceAll('\u00A0', ' ').replaceAll('\u202F', ' ');

String _money(int kopecks) => _t(formatMoney(kopecks));

const _small = pw.TextStyle(fontSize: 10, color: PdfColors.grey700);

Future<Uint8List> buildOrderPdf(OrderDocument d) async {
  final regular = pw.Font.ttf(
    await rootBundle.load('assets/fonts/PT_Sans-Web-Regular.ttf'),
  );
  final bold = pw.Font.ttf(
    await rootBundle.load('assets/fonts/PT_Sans-Web-Bold.ttf'),
  );

  final doc = pw.Document(
    title: 'Заказ-наряд № ${d.number}',
    author: d.shop.name.isEmpty ? 'OilPro' : d.shop.name,
    theme: pw.ThemeData.withFont(base: regular, bold: bold),
  );

  final works = d.lines.where((l) => l.isWork).toList();
  final goods = d.lines.where((l) => !l.isWork).toList();
  final debt = d.totalKopecks - d.paidKopecks;

  doc.addPage(
    pw.MultiPage(
      pageFormat: PdfPageFormat.a4,
      margin: const pw.EdgeInsets.fromLTRB(36, 36, 36, 44),
      footer: (ctx) => pw.Align(
        alignment: pw.Alignment.centerRight,
        child: pw.Text(
          'Стр. ${ctx.pageNumber} из ${ctx.pagesCount}',
          style: const pw.TextStyle(fontSize: 9, color: PdfColors.grey600),
        ),
      ),
      build: (ctx) => [
        _header(d),
        pw.SizedBox(height: 16),
        _info(d),
        pw.SizedBox(height: 16),
        if (works.isNotEmpty) ..._section('Работы', works),
        if (goods.isNotEmpty) ..._section('Товары', goods),
        pw.SizedBox(height: 4),
        _totals(d, debt),
        pw.SizedBox(height: 28),
        _signatures(),
      ],
    ),
  );

  return doc.save();
}

pw.Widget _header(OrderDocument d) => pw.Row(
  crossAxisAlignment: pw.CrossAxisAlignment.start,
  mainAxisAlignment: pw.MainAxisAlignment.spaceBetween,
  children: [
    pw.Expanded(
      child: pw.Column(
        crossAxisAlignment: pw.CrossAxisAlignment.start,
        children: [
          pw.Text(
            _t(d.shop.name.isEmpty ? 'Автосервис' : d.shop.name),
            style: pw.TextStyle(fontSize: 16, fontWeight: pw.FontWeight.bold),
          ),
          if (d.shop.address.isNotEmpty)
            pw.Text(_t(d.shop.address), style: _small),
          if (d.shop.phone.isNotEmpty) pw.Text(_t(d.shop.phone), style: _small),
        ],
      ),
    ),
    pw.Column(
      crossAxisAlignment: pw.CrossAxisAlignment.end,
      children: [
        pw.Text(
          'Заказ-наряд № ${d.number}',
          style: pw.TextStyle(fontSize: 16, fontWeight: pw.FontWeight.bold),
        ),
        pw.Text('от ${_t(formatDateTime(d.date))}', style: _small),
      ],
    ),
  ],
);

pw.Widget _info(OrderDocument d) {
  pw.Widget row(String label, String value) => pw.Padding(
    padding: const pw.EdgeInsets.symmetric(vertical: 2),
    child: pw.Row(
      crossAxisAlignment: pw.CrossAxisAlignment.start,
      children: [
        pw.SizedBox(width: 90, child: pw.Text(label, style: _small)),
        pw.Expanded(child: pw.Text(_t(value))),
      ],
    ),
  );

  final phone = d.clientPhone;
  final vin = d.vin;
  return pw.Container(
    padding: const pw.EdgeInsets.all(10),
    decoration: pw.BoxDecoration(
      border: pw.Border.all(color: PdfColors.grey400, width: 0.5),
      borderRadius: const pw.BorderRadius.all(pw.Radius.circular(4)),
    ),
    child: pw.Column(
      children: [
        row('Заказчик', d.clientName),
        if (phone != null && phone.isNotEmpty) row('Телефон', phone),
        row('Автомобиль', d.vehicle),
        row('Госномер', d.plate),
        if (vin != null && vin.isNotEmpty) row('VIN', vin),
        row('Пробег', '${formatKm(d.mileage)} км'),
      ],
    ),
  );
}

List<pw.Widget> _section(String title, List<DocLine> lines) {
  pw.Widget cell(
    String text, {
    pw.TextAlign align = pw.TextAlign.left,
    bool header = false,
  }) => pw.Padding(
    padding: const pw.EdgeInsets.symmetric(horizontal: 3, vertical: 4),
    child: pw.Text(
      _t(text),
      textAlign: align,
      style: pw.TextStyle(
        fontSize: header ? 9 : 10,
        color: header ? PdfColors.grey700 : PdfColors.black,
      ),
    ),
  );

  final subtotal = lines.fold<int>(0, (s, l) => s + l.sumKopecks);

  return [
    pw.Text(
      title,
      style: pw.TextStyle(fontSize: 12, fontWeight: pw.FontWeight.bold),
    ),
    pw.SizedBox(height: 4),
    pw.Table(
      columnWidths: const <int, pw.TableColumnWidth>{
        0: pw.FixedColumnWidth(22),
        1: pw.FlexColumnWidth(),
        2: pw.FixedColumnWidth(34),
        3: pw.FixedColumnWidth(48),
        4: pw.FixedColumnWidth(68),
        5: pw.FixedColumnWidth(72),
      },
      border: const pw.TableBorder(
        top: pw.BorderSide(color: PdfColors.grey500, width: 0.5),
        bottom: pw.BorderSide(color: PdfColors.grey500, width: 0.5),
        horizontalInside: pw.BorderSide(color: PdfColors.grey300, width: 0.5),
      ),
      children: [
        pw.TableRow(
          decoration: const pw.BoxDecoration(color: PdfColors.grey200),
          children: [
            cell('№', header: true),
            cell('Наименование', header: true),
            cell('Ед.', header: true),
            cell('Кол-во', align: pw.TextAlign.right, header: true),
            cell('Цена', align: pw.TextAlign.right, header: true),
            cell('Сумма', align: pw.TextAlign.right, header: true),
          ],
        ),
        for (var i = 0; i < lines.length; i++)
          pw.TableRow(
            children: [
              cell('${i + 1}'),
              cell(lines[i].title),
              cell(lines[i].unit),
              cell(formatQty(lines[i].qtyMilli), align: pw.TextAlign.right),
              cell(_money(lines[i].priceKopecks), align: pw.TextAlign.right),
              cell(_money(lines[i].sumKopecks), align: pw.TextAlign.right),
            ],
          ),
      ],
    ),
    pw.Align(
      alignment: pw.Alignment.centerRight,
      child: pw.Padding(
        padding: const pw.EdgeInsets.only(top: 4),
        child: pw.Text(
          'Итого: ${_money(subtotal)}',
          style: pw.TextStyle(fontSize: 10, fontWeight: pw.FontWeight.bold),
        ),
      ),
    ),
    pw.SizedBox(height: 12),
  ];
}

pw.Widget _totals(OrderDocument d, int debt) {
  pw.Widget row(
    String label,
    String value, {
    bool bold = false,
    double size = 11,
    PdfColor color = PdfColors.black,
  }) {
    final style = pw.TextStyle(
      fontSize: size,
      color: color,
      fontWeight: bold ? pw.FontWeight.bold : pw.FontWeight.normal,
    );
    return pw.Padding(
      padding: const pw.EdgeInsets.only(top: 3),
      child: pw.Row(
        mainAxisAlignment: pw.MainAxisAlignment.end,
        children: [
          pw.Text(label, style: style),
          pw.SizedBox(width: 12),
          pw.SizedBox(
            width: 100,
            child: pw.Text(value, textAlign: pw.TextAlign.right, style: style),
          ),
        ],
      ),
    );
  }

  return pw.Column(
    crossAxisAlignment: pw.CrossAxisAlignment.end,
    children: [
      row('Итого к оплате', _money(d.totalKopecks), bold: true, size: 13),
      if (d.paidKopecks > 0) row('Оплачено', _money(d.paidKopecks)),
      if (debt > 0)
        row(
          'Остаток к оплате',
          _money(debt),
          bold: true,
          color: PdfColors.red800,
        )
      else if (d.totalKopecks > 0)
        row('Оплачено полностью', '', color: PdfColors.green800),
    ],
  );
}

pw.Widget _signatures() {
  pw.Widget line(String label) => pw.Column(
    crossAxisAlignment: pw.CrossAxisAlignment.start,
    children: [
      pw.Container(height: 0.6, color: PdfColors.grey700),
      pw.SizedBox(height: 3),
      pw.Text(label, style: _small),
    ],
  );

  return pw.Column(
    crossAxisAlignment: pw.CrossAxisAlignment.start,
    children: [
      pw.Text(
        'Работы выполнены, автомобиль принят. Претензий по объёму и качеству '
        'не имею.',
        style: _small,
      ),
      pw.SizedBox(height: 22),
      pw.Row(
        children: [
          pw.Expanded(child: line('Исполнитель')),
          pw.SizedBox(width: 30),
          pw.Expanded(child: line('Заказчик')),
        ],
      ),
    ],
  );
}
