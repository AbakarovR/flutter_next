import 'orders_repository.dart';

/// Дополнительные методы для работ. extension добавляет их к
/// OrdersRepository, не меняя сам файл репозитория.
extension WorkExtras on OrdersRepository {
  /// Последняя цена каждой работы: «Замена масла» → 80000 (копейки).
  /// Берём из прошлых заказов, новые строки перекрывают старые.
  Future<Map<String, int>> lastWorkPrices() async {
    final rows = await db
        .customSelect(
          '''
      SELECT title, price_kopecks FROM (
        SELECT title, price_kopecks,
               ROW_NUMBER() OVER (
                 PARTITION BY title ORDER BY created_at DESC, rowid DESC
               ) AS rn
        FROM order_items
        WHERE kind = 'work' AND deleted_at IS NULL AND price_kopecks > 0
      ) WHERE rn = 1
    ''',
          readsFrom: {db.orderItems},
        )
        .get();
    return {
      for (final r in rows)
        r.read<String>('title'): r.read<int>('price_kopecks'),
    };
  }

  /// Добавляет несколько работ одним действием (название, цена в копейках).
  /// Транзакция: либо добавились все, либо ни одной.
  Future<void> addWorkItems(String orderId, List<(String, int)> works) =>
      db.transaction(() async {
        for (final (title, price) in works) {
          await addWorkItem(
            orderId,
            title: title,
            qtyMilli: 1000,
            priceKopecks: price,
          );
        }
      });
}
