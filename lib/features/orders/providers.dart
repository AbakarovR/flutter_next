import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../core/database/app_database.dart';
import '../../core/database/database_provider.dart';
import '../inventory/providers.dart';
import 'data/orders_repository.dart';

final ordersRepositoryProvider = Provider<OrdersRepository>(
  (ref) => OrdersRepository(
    ref.watch(databaseProvider),
    ref.watch(inventoryRepositoryProvider),
  ),
);

/// Заказы «В работе» и последние проведённые. Размер порции задаёт экран.
final ordersRecentProvider = StreamProvider.autoDispose
    .family<List<OrderListItem>, int>(
      (ref, completedLimit) => ref
          .watch(ordersRepositoryProvider)
          .watchRecent(completedLimit: completedLimit),
    );

/// Вся история. Подписка живёт, только пока в поиске есть запрос.
final ordersSearchProvider = StreamProvider.autoDispose<List<OrderListItem>>(
  (ref) => ref.watch(ordersRepositoryProvider).watchList(),
);

final orderProvider = StreamProvider.autoDispose.family<OrderListItem?, String>(
  (ref, id) => ref.watch(ordersRepositoryProvider).watchOrder(id),
);

final orderItemsProvider = StreamProvider.autoDispose
    .family<List<OrderItem>, String>(
      (ref, id) => ref.watch(ordersRepositoryProvider).watchItems(id),
    );
