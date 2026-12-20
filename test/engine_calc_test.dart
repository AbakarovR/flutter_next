import 'package:flutter_next/core/database/app_database.dart';
import 'package:flutter_next/features/orders/data/engine_calc.dart';
import 'package:flutter_test/flutter_test.dart';

Product product(
  String id, {
  String name = 'Масло',
  String unit = 'л',
  int stock = 10000,
}) => Product(
  id: id,
  createdAt: DateTime.utc(2026, 12, 1),
  updatedAt: DateTime.utc(2026, 12, 1),
  name: name,
  kind: ProductKind.oil,
  unit: unit,
  priceKopecks: 90000,
  costKopecks: 0,
  stockMilli: stock,
  minStockMilli: 0,
);

void main() {
  group('свободный остаток', () {
    test('склад минус заказ минус выбранное в окне', () {
      final oil = product('p1');
      final free = engineFreeMilli(
        product: oil,
        inOrderMilli: 1000,
        uses: const [EngineUse('oil', 'p1', 4000)],
      );
      expect(free, 5000);
    });

    test('исключённая строка не учитывается (её собственный максимум)', () {
      final oil = product('p1');
      final free = engineFreeMilli(
        product: oil,
        inOrderMilli: 1000,
        uses: const [EngineUse('oil', 'p1', 4000)],
        except: 'oil',
      );
      expect(free, 9000);
    });

    test('учитывается только тот же товар', () {
      final oil = product('p1');
      final free = engineFreeMilli(
        product: oil,
        inOrderMilli: 0,
        uses: const [EngineUse('a', 'p2', 5000)],
      );
      expect(free, 10000);
    });

    test('несколько строк одного товара складываются', () {
      final filter = product('p1', unit: 'шт', stock: 5000);
      final free = engineFreeMilli(
        product: filter,
        inOrderMilli: 0,
        uses: const [EngineUse('a', 'p1', 1000), EngineUse('b', 'p1', 2000)],
      );
      expect(free, 2000);
    });

    test('отрицательный остаток даёт отрицательный свободный', () {
      final oil = product('p1', stock: -2000);
      expect(
        engineFreeMilli(product: oil, inOrderMilli: 0, uses: const []),
        -2000,
      );
    });
  });

  test('наличие: литры любой остаток, штуки от одной', () {
    expect(engineHasStock('л', 500), isTrue);
    expect(engineHasStock('л', 0), isFalse);
    expect(engineHasStock('л', -1000), isFalse);
    expect(engineHasStock('шт', 999), isFalse);
    expect(engineHasStock('шт', 1000), isTrue);
  });

  group('итог окна', () {
    test('масло, фильтры, работы и другие товары', () {
      final total = engineTotalKopecks(
        oilQtyMilli: 4500,
        oilPriceKopecks: 90000, // 4,5 л по 900 ₽ = 4050 ₽
        filters: const [
          (productPrice: 35000, workPrice: 50000, workInOrder: false),
          // работа уже в заказе: её цену второй раз не берём
          (productPrice: 20000, workPrice: 30000, workInOrder: true),
        ],
        extras: const [(qtyMilli: 2000, priceKopecks: 15000)],
      );
      expect(total, 540000);
    });

    test('без масла остаётся только остальное', () {
      final total = engineTotalKopecks(
        oilQtyMilli: 0,
        oilPriceKopecks: 90000,
        filters: const [
          (productPrice: 35000, workPrice: 0, workInOrder: false),
        ],
        extras: const [],
      );
      expect(total, 35000);
    });

    test('округление до копейки', () {
      expect(engineLineKopecks(333, 100), 33); // 33,3
      expect(engineLineKopecks(335, 100), 34); // 33,5 округляется вверх
    });
  });

  group('общая проверка склада', () {
    test('в пределах остатка ошибки нет', () {
      final error = engineStockError(
        uses: const [EngineUse('oil', 'p1', 4000)],
        products: [product('p1', stock: 5000)],
        inOrder: const {},
      );
      expect(error, isNull);
    });

    test('больше, чем свободно: сообщение с доступным количеством', () {
      final error = engineStockError(
        uses: const [EngineUse('oil', 'p1', 2500)],
        products: [product('p1', stock: 3000)],
        inOrder: const {'p1': 1000},
      );
      expect(error, '«Масло»: доступно только 2 л');
    });

    test('товара нет на складе', () {
      final error = engineStockError(
        uses: const [EngineUse('oil', 'p1', 1000)],
        products: [product('p1', stock: 0)],
        inOrder: const {},
      );
      expect(error, '«Масло» на складе больше нет');
    });

    test('отрицательный остаток считается как «нет»', () {
      final error = engineStockError(
        uses: const [EngineUse('oil', 'p1', 1000)],
        products: [product('p1', stock: -2000)],
        inOrder: const {},
      );
      expect(error, '«Масло» на складе больше нет');
    });

    test('один товар в нескольких строках суммируется', () {
      final error = engineStockError(
        uses: const [EngineUse('oil', 'p1', 3000), EngineUse('x', 'p1', 3000)],
        products: [product('p1', stock: 5000)],
        inOrder: const {},
      );
      expect(error, '«Масло»: доступно только 5 л');
    });
  });
}
