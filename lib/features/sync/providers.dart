import 'dart:async';

import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../core/database/database_provider.dart';
import '../../core/utils/error_log.dart';
import 'auth_providers.dart';
import 'data/realtime_sync.dart';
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

/// Оповещения сервера: при любом изменении мастерской запускают обмен.
final realtimeSyncProvider = Provider<RealtimeSync>((ref) {
  final realtime = RealtimeSync(
    () => unawaited(
      ref.read(syncControllerProvider.notifier).syncNow(auto: true),
    ),
  );
  ref.onDispose(realtime.dispose);
  return realtime;
});

bool _isNetworkError(Object error) {
  final text = error.toString();
  return error is TimeoutException ||
      text.contains('SocketException') ||
      text.contains('ClientException') ||
      text.contains('HandshakeException') ||
      text.contains('Failed host lookup');
}

class SyncController extends Notifier<SyncStatus> {
  Future<SyncOutcome>? _current;
  bool _rerun = false;

  @override
  SyncStatus build() => const SyncStatus();

  /// auto = запуск по таймеру, оповещению или изменению данных: молча ничего
  /// не делает, если устройство ещё не подключено к мастерской.
  ///
  /// Если обмен уже идёт, новый не запускается параллельно: текущий
  /// получает пометку «после тебя ещё раз», чтобы свежее изменение не
  /// потерялось.
  Future<SyncOutcome> syncNow({
    bool auto = false,
    bool confirmedMerge = false,
  }) {
    final running = _current;
    if (running != null) {
      _rerun = true;
      return running;
    }
    final future = _runLoop(auto: auto, confirmedMerge: confirmedMerge);
    _current = future;
    return future.whenComplete(() => _current = null);
  }

  Future<SyncOutcome> _runLoop({
    required bool auto,
    required bool confirmedMerge,
  }) async {
    var outcome = await _syncOnce(auto: auto, confirmedMerge: confirmedMerge);
    var rounds = 0;
    while (_rerun && rounds < 3 && outcome == SyncOutcome.done) {
      _rerun = false;
      rounds++;
      outcome = await _syncOnce(auto: true, confirmedMerge: false);
    }
    _rerun = false;
    return outcome;
  }

  /// Перед проведением заказа или продажей подтягивает свежие остатки.
  /// Если связи нет или обмен затянулся, работаем с тем, что есть.
  Future<void> refreshBeforeSale() async {
    try {
      await syncNow(auto: true).timeout(const Duration(seconds: 4));
    } catch (_) {
      // Нет связи: остаток проверится по данным этого устройства.
    }
  }

  Future<SyncOutcome> _syncOnce({
    required bool auto,
    required bool confirmedMerge,
  }) async {
    final db = ref.read(databaseProvider);
    if (auto && await SyncService.boundWorkspace(db) == null) {
      return SyncOutcome.skipped;
    }

    state = state.copyWith(running: true, clearError: true);
    try {
      final client = await SupabaseGateway.client();
      if (client == null || client.auth.currentSession == null) {
        await ref.read(realtimeSyncProvider).stop();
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

      // Оповещения необязательны: сбой подписки не должен ломать обмен.
      try {
        await ref.read(realtimeSyncProvider).ensure(client, workshop.id);
      } catch (error, stack) {
        await ErrorLog.write(error, stack);
      }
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
      // Обрыв связи это обычное дело: в журнал его не пишем.
      if (!_isNetworkError(error)) await ErrorLog.write(error, stack);
      state = state.copyWith(running: false, error: describeSyncError(error));
      return SyncOutcome.failed;
    }
  }
}

final syncControllerProvider = NotifierProvider<SyncController, SyncStatus>(
  SyncController.new,
);

/// Автозапуск. Без входа и без привязки к мастерской ничего не делает.
///  • любое изменение данных на устройстве: отправка через 1 секунду;
///  • через 10 секунд после старта: полный обмен;
///  • страховка: опрос раз в 30 секунд, пока оповещения не подключены, и
///    раз в 2 минуты, когда подключены.
final syncSchedulerProvider = Provider<void>((ref) {
  final db = ref.read(databaseProvider);
  Timer? debounce;

  void full() =>
      unawaited(ref.read(syncControllerProvider.notifier).syncNow(auto: true));

  // Любая запись в базу этого устройства: если есть что отправить,
  // отправляем почти сразу, а не ждём таймера.
  final changes = db.tableUpdates().listen((_) {
    debounce?.cancel();
    debounce = Timer(const Duration(seconds: 1), () async {
      final pending = await ref
          .read(syncQueueRepositoryProvider)
          .pendingCount();
      if (pending > 0) full();
    });
  });

  final first = Timer(const Duration(seconds: 10), full);

  final poll = Timer.periodic(const Duration(seconds: 30), (_) {
    final connected = ref.read(realtimeSyncProvider).connected;
    final last = ref.read(syncControllerProvider).lastSync;
    final due =
        last == null ||
        DateTime.now().difference(last) >= const Duration(minutes: 2);
    if (!connected || due) full();
  });

  ref.onDispose(() {
    debounce?.cancel();
    unawaited(changes.cancel());
    first.cancel();
    poll.cancel();
  });
});
