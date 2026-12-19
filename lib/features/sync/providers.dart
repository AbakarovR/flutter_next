import 'dart:async';

import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../core/database/database_provider.dart';
import '../../core/utils/error_log.dart';
import 'auth_providers.dart';
import 'data/sync_queue_repository.dart';
import 'data/sync_service.dart';

final syncQueueRepositoryProvider = Provider<SyncQueueRepository>(
  (ref) => SyncQueueRepository(ref.watch(databaseProvider)),
);

final pendingSyncCountProvider = FutureProvider<int>(
  (ref) => ref.watch(syncQueueRepositoryProvider).pendingCount(),
);

enum SyncOutcome { done, needsConfirmation, mismatch, skipped, failed }

class SyncStatus {
  const SyncStatus({
    this.running = false,
    this.lastSync,
    this.lastResult,
    this.error,
  });

  final bool running;
  final DateTime? lastSync;
  final SyncResult? lastResult;
  final String? error;

  SyncStatus copyWith({
    bool? running,
    String? error,
    bool clearError = false,
  }) => SyncStatus(
    running: running ?? this.running,
    lastSync: lastSync,
    lastResult: lastResult,
    error: clearError ? null : (error ?? this.error),
  );
}

class SyncController extends Notifier<SyncStatus> {
  @override
  SyncStatus build() => const SyncStatus();

  /// auto = запуск по таймеру: молча ничего не делает, если устройство ещё
  /// не подключено к мастерской.
  Future<SyncOutcome> syncNow({
    bool auto = false,
    bool confirmedMerge = false,
  }) async {
    if (state.running) return SyncOutcome.skipped;
    final db = ref.read(databaseProvider);
    if (auto && await SyncService.boundWorkspace(db) == null) {
      return SyncOutcome.skipped;
    }

    state = state.copyWith(running: true, clearError: true);
    try {
      final client = await SupabaseGateway.client();
      if (client == null || client.auth.currentSession == null) {
        state = state.copyWith(running: false);
        return SyncOutcome.skipped;
      }
      final workshop = await ref.read(workshopProvider.future);
      if (workshop == null) {
        state = state.copyWith(running: false);
        return SyncOutcome.skipped;
      }

      final result = await SyncService(
        db,
        client,
      ).run(workspaceId: workshop.id, confirmedMerge: confirmedMerge);
      state = SyncStatus(
        lastSync: DateTime.now(),
        lastResult: result,
        error: result.lastError,
      );
      ref.invalidate(pendingSyncCountProvider);
      return SyncOutcome.done;
    } on SyncNeedsConfirmation {
      state = state.copyWith(running: false);
      return SyncOutcome.needsConfirmation;
    } on SyncWorkspaceMismatch {
      state = state.copyWith(
        running: false,
        error:
            'Эта база уже привязана к другой мастерской. Войдите в тот же '
            'аккаунт, с которым начинали синхронизацию.',
      );
      return SyncOutcome.mismatch;
    } catch (error, stack) {
      await ErrorLog.write(error, stack);
      state = state.copyWith(running: false, error: describeSyncError(error));
      return SyncOutcome.failed;
    }
  }
}

final syncControllerProvider = NotifierProvider<SyncController, SyncStatus>(
  SyncController.new,
);

/// Автозапуск: через 10 секунд после старта и затем раз в 2 минуты.
/// Без входа и без привязки к мастерской ничего не делает.
final syncSchedulerProvider = Provider<void>((ref) {
  void tick() =>
      unawaited(ref.read(syncControllerProvider.notifier).syncNow(auto: true));

  final first = Timer(const Duration(seconds: 10), tick);
  final periodic = Timer.periodic(const Duration(minutes: 2), (_) => tick());
  ref.onDispose(() {
    first.cancel();
    periodic.cancel();
  });
});
