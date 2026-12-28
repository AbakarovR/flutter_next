import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:supabase_flutter/supabase_flutter.dart' show PostgrestException;

import '../../../core/database/app_database.dart';
import '../../../core/database/database_provider.dart';
import '../../../core/utils/error_log.dart';
import '../../../core/utils/user_error.dart';
import '../../orders/providers.dart';
import '../../reports/providers.dart';
import '../auth_providers.dart';
import '../providers.dart';
import 'sync_service.dart';

/// Сервер явно запретил операцию.
class ServerRejected implements UserFacingException {
  const ServerRejected(this.message);
  final String message;

  @override
  String toString() => message;
}

final onlineStockProvider = Provider<OnlineStock>(OnlineStock.new);

class OnlineStock {
  OnlineStock(this.ref);
  final Ref ref;

  Future<void> _refresh() =>
      ref.read(syncControllerProvider.notifier).refreshBeforeSale();

  /// true: сервер всё проверил и записал. false: работаем офлайн.
  Future<bool> _call(String function, Map<String, Object?> params) async {
    final workspaceId = await SyncService.boundWorkspace(
      ref.read(databaseProvider),
    );
    if (workspaceId == null) return false;
    final client = await SupabaseGateway.client();
    if (client == null || client.auth.currentSession == null) return false;

    Future<void> send() async {
      await client.rpc(
        function,
        params: {'p_workspace_id': workspaceId, ...params},
      );
    }

    try {
      await send().timeout(const Duration(seconds: 6));
      return true;
    } on PostgrestException catch (error, stack) {
      if (error.code == 'P0001') {
        await _refresh();
        throw ServerRejected(error.message);
      }
      await ErrorLog.write(error, stack);
      return false;
    } catch (_) {
      return false; // нет связи
    }
  }

  Future<void> completeOrder(String orderId) async {
    await _refresh();
    final repo = ref.read(ordersRepositoryProvider);
    final plan = await repo.planCompletion(orderId);
    final confirmed =
        plan.movements.isNotEmpty &&
        await _call('reserve_order', {
          'p_order_id': orderId,
          'p_total': plan.total,
          'p_movements': [
            for (final m in plan.movements)
              {
                'id': m.id,
                'product_id': m.productId,
                'delta_milli': m.deltaMilli,
              },
          ],
        });
    await repo.complete(orderId, serverConfirmed: confirmed);
  }

  Future<bool> sell(
    Product product, {
    required int qtyMilli,
    required int priceKopecks,
    String? note,
  }) async {
    await _refresh();
    final saleId = newId();
    final movementId = newId();
    final confirmed = await _call('reserve_sale', {
      'p_sale_id': saleId,
      'p_movement_id': movementId,
      'p_product_id': product.id,
      'p_qty': qtyMilli,
      'p_price': priceKopecks,
      'p_note': note,
    });
    return ref
        .read(reportsRepositoryProvider)
        .sell(
          product,
          qtyMilli: qtyMilli,
          priceKopecks: priceKopecks,
          note: note,
          saleId: saleId,
          movementId: movementId,
          serverConfirmed: confirmed,
        );
  }
}
