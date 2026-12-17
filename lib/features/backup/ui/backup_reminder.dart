import 'package:cupertino_ui/cupertino_ui.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../core/widgets/glass.dart';
import '../../../core/widgets/ui_kit.dart';
import '../providers.dart';
import 'backup_page.dart';

/// Если человек закрыл напоминание, не показываем его до перезапуска.
bool _dismissed = false;

class BackupReminder extends ConsumerStatefulWidget {
  const BackupReminder({super.key});

  @override
  ConsumerState<BackupReminder> createState() => _BackupReminderState();
}

class _BackupReminderState extends ConsumerState<BackupReminder> {
  @override
  Widget build(BuildContext context) {
    if (_dismissed) return const SizedBox.shrink();

    final age = ref.watch(backupAgeDaysProvider);
    if (!age.hasValue) return const SizedBox.shrink();
    final days = age.value;
    if (days != null && days < 7) return const SizedBox.shrink();

    final title = days == null
        ? 'Копия вне телефона ещё не создавалась'
        : 'Копию не сохраняли $days дн.';

    return Padding(
      padding: const EdgeInsets.fromLTRB(16, 8, 16, 4),
      child: Glass(
        radius: 17,
        child: Row(
          children: [
            Expanded(
              child: CupertinoButton(
                padding: const EdgeInsets.symmetric(
                  horizontal: 14,
                  vertical: 12,
                ),
                alignment: Alignment.centerLeft,
                onPressed: () => openPage(context, const BackupPage()),
                child: Row(
                  children: [
                    const Icon(
                      CupertinoIcons.exclamationmark_shield,
                      color: CupertinoColors.systemOrange,
                      size: 24,
                    ),
                    const SizedBox(width: 10),
                    Expanded(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Text(
                            title,
                            style: TextStyle(
                              fontSize: 15,
                              fontWeight: FontWeight.w600,
                              color: CupertinoColors.label.resolveFrom(context),
                            ),
                          ),
                          Text(
                            'Нажмите, чтобы сохранить копию',
                            style: TextStyle(
                              fontSize: 13,
                              color: CupertinoColors.systemGrey.resolveFrom(
                                context,
                              ),
                            ),
                          ),
                        ],
                      ),
                    ),
                  ],
                ),
              ),
            ),
            CupertinoButton(
              padding: const EdgeInsets.all(12),
              onPressed: () => setState(() => _dismissed = true),
              child: Icon(
                CupertinoIcons.xmark_circle_fill,
                size: 22,
                color: CupertinoColors.systemGrey3.resolveFrom(context),
              ),
            ),
          ],
        ),
      ),
    );
  }
}
