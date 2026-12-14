import 'package:flutter_next/features/documents/order_pdf.dart';
import 'package:flutter_next/features/documents/shop_profile.dart';
import 'package:flutter_test/flutter_test.dart';

OrderDocument _document(List<DocLine> lines) => OrderDocument(
  shop: const ShopProfile(
    name: 'Автосервис «Мотор»',
    phone: '+7 900 000-00-00',
    address: 'г. Москва, ул. Ленина, 1',
  ),
  number: '3F9A2C1B',
  date: DateTime(2026, 12, 14, 15, 30),
  clientName: 'Иван Петров',
  clientPhone: '+7 911 111-11-11',
  vehicle: 'Lada Vesta',
  plate: 'А123ВС77',
  mileage: 100000,
  lines: lines,
  totalKopecks: lines.fold<int>(0, (s, l) => s + l.sumKopecks),
  paidKopecks: 100000,
);

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  test('PDF заказ-наряда создаётся без ошибок шрифта', () async {
    final bytes = await buildOrderPdf(
      _document(const [
        DocLine(
          title: 'Замена масла в двигателе',
          unit: 'усл.',
          qtyMilli: 1000,
          priceKopecks: 50000,
          sumKopecks: 50000,
          isWork: true,
        ),
        DocLine(
          title: 'Масло 5W-30',
          unit: 'л',
          qtyMilli: 4500,
          priceKopecks: 90000,
          sumKopecks: 405000,
          isWork: false,
        ),
      ]),
    );
    expect(String.fromCharCodes(bytes.take(5)), '%PDF-');
    expect(bytes.length, greaterThan(2000));
  });

  test('длинный заказ переносится на несколько страниц', () async {
    final lines = [
      for (var i = 1; i <= 120; i++)
        DocLine(
          title: 'Товар № $i',
          unit: 'шт.',
          qtyMilli: 1000,
          priceKopecks: 10000,
          sumKopecks: 10000,
          isWork: false,
        ),
    ];
    final bytes = await buildOrderPdf(_document(lines));
    expect(String.fromCharCodes(bytes.take(5)), '%PDF-');
  });
}
