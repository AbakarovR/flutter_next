import 'package:cupertino_ui/cupertino_ui.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../core/widgets/ui_kit.dart';
import '../auth_providers.dart';
import '../providers.dart';

/// Блок «Обмен данными» на экране синхронизации.
class SyncSection extends ConsumerStatefulWidget {
  const SyncSection({super.key});

  @override
  ConsumerState<SyncSection> createState() => _SyncSectionState();
}

class _SyncSectionState extends ConsumerState<SyncSection> {
  @override
  void initState() {
    super.initState();
    // Счётчик ожидающих изменений обновляем при каждом открытии экрана.
    Future.microtask(() => ref.invalidate(pendingSyncCountProvider));
  }

  String _when(DateTime t) {
    String two(int n) => n.toString().padLeft(2, '0');
    final now = DateTime.now();
    final time = '${two(t.hour)}:${two(t.minute)}';
    final today =
        t.year == now.year && t.month == now.month && t.day == now.day;
    return today ? 'сегодня в $time' : '${two(t.day)}.${two(t.month)} в $time';
  }

  Future<void> _sync() async {
    final controller = ref.read(syncControllerProvider.notifier);
    final outcome = await controller.syncNow();
    if (outcome != SyncOutcome.needsConfirmation || !mounted) return;

    final merge = await confirm(
      context,
      'Объединить данные?',
      'В облаке уже есть данные, и на этом устройстве они тоже есть. '
          'Они объединятся. Если эти данные не копировались с другого '
          'устройства, одинаковые клиенты или товары могут задвоиться. '
          'Рекомендуем сначала сделать резервную копию.',
      action: 'Объединить',
      destructive: false,
    );
    if (merge) await controller.syncNow(confirmedMerge: true);
  }

  String _subtitle(SyncStatus status, int pending) {
    if (status.running) return 'Подождите…';

    final result = status.lastResult;
    final last = status.lastSync;
    final lines = <String>[
      pending > 0 ? 'Ждут отправки: $pending' : 'Всё отправлено',
    ];

    if (last != null) {
      final counts = result == null
          ? ''
          : ' (получено: ${result.pulled}, отправлено: ${result.pushed})';
      lines.add('Обновлено ${_when(last)}$counts');
    }
    if (result != null && result.failed > 0) {
      lines.add('Не отправлено: ${result.failed}');
    }
    if (result != null && result.skipped > 0) {
      lines.add('Пропущено при получении: ${result.skipped}');
    }
    final error = status.error;
    if (error != null) {
      lines.add(error);
    }
    return lines.join('\n');
  }

  @override
  Widget build(BuildContext context) {
    final workshop = ref.watch(workshopProvider).value;
    if (workshop == null) return const SizedBox.shrink();
    final status = ref.watch(syncControllerProvider);
    final pending = ref.watch(pendingSyncCountProvider).value ?? 0;
    final realtime = ref.watch(realtimeSyncProvider);

    return LiquidSection(
      header: const Text('Обмен данными'),
      footer: const Text(
        'Изменения отправляются сразу, а чужие приходят через 1-3 секунды. '
        'Без интернета приложение работает как обычно, всё отправится позже.',
      ),
      children: [
        CupertinoListTile(
          leading: const Icon(CupertinoIcons.arrow_2_circlepath),
          title: Text(
            status.running ? 'Идёт синхронизация…' : 'Синхронизировать сейчас',
          ),
          subtitle: Text(_subtitle(status, pending), maxLines: 6),
          onTap: status.running ? null : _sync,
        ),
        CupertinoListTile(
          leading: const Icon(CupertinoIcons.bolt),
          title: const Text('Мгновенные оповещения'),
          subtitle: ValueListenableBuilder<String>(
            valueListenable: realtime.state,
            builder: (_, value, _) => Text(value, maxLines: 3),
          ),
        ),
      ],
    );
  }
}
