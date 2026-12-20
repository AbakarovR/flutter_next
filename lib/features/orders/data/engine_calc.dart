import '../../../core/database/app_database.dart';
import '../../../core/utils/money.dart';

/// Одна выбранная в окне «Двигатель» позиция: какой товар и сколько его берём.
/// [owner] нужен, чтобы исключить строку из подсчёта её же максимума.
class EngineUse {
  const EngineUse(this.owner, this.productId, this.qtyMilli);

  final Object owner;
  final String productId;
  final int qtyMilli;
}

/// Сколько товара ещё свободно: склад минус то, что уже лежит в заказе,
/// минус всё, что выбрано в окне. [except] — строка, которую не считаем
/// (для её собственного максимума).
int engineFreeMilli({
  required Product product,
  required int inOrderMilli,
  required Iterable<EngineUse> uses,
  Object? except,
}) {
  var used = inOrderMilli;
  for (final use in uses) {
    if (use.productId == product.id && !identical(use.owner, except)) {
      used += use.qtyMilli;
    }
  }
  return product.stockMilli - used;
}

/// Есть ли что взять: литровым достаточно любого остатка, штучным нужна 1 шт.
bool engineHasStock(String unit, int freeMilli) =>
    unit == 'л' ? freeMilli > 0 : freeMilli >= 1000;

/// Стоимость позиции: количество (в тысячных) на цену, с округлением
/// до копейки.
int engineLineKopecks(int qtyMilli, int priceKopecks) =>
    (qtyMilli * priceKopecks + 500) ~/ 1000;

/// Итог окна. Если масло не выбрано, передайте [oilQtyMilli] = 0.
/// Работа по замене фильтра не считается, если она уже есть в заказе.
int engineTotalKopecks({
  required int oilQtyMilli,
  required int oilPriceKopecks,
  required Iterable<({int productPrice, int workPrice, bool workInOrder})>
  filters,
  required Iterable<({int qtyMilli, int priceKopecks})> extras,
}) {
  var sum = engineLineKopecks(oilQtyMilli, oilPriceKopecks);
  for (final f in filters) {
    sum += f.productPrice;
    if (!f.workInOrder) sum += f.workPrice;
  }
  for (final e in extras) {
    sum += engineLineKopecks(e.qtyMilli, e.priceKopecks);
  }
  return sum;
}

/// Общая проверка склада перед сохранением: сколько всего хотим взять по
/// каждому товару. Возвращает текст ошибки или null, если всё в порядке.
String? engineStockError({
  required Iterable<EngineUse> uses,
  required List<Product> products,
  required Map<String, int> inOrder,
}) {
  final wanted = <String, int>{};
  for (final use in uses) {
    wanted[use.productId] = (wanted[use.productId] ?? 0) + use.qtyMilli;
  }
  for (final entry in wanted.entries) {
    final p = products.firstWhere((x) => x.id == entry.key);
    final free = p.stockMilli - (inOrder[p.id] ?? 0);
    if (entry.value > free) {
      return free <= 0
          ? '«${p.name}» на складе больше нет'
          : '«${p.name}»: доступно только ${formatQty(free)} ${p.unit}';
    }
  }
  return null;
}
