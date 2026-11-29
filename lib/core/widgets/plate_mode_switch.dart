import 'package:cupertino_ui/cupertino_ui.dart';

/// Переключатель «Нестандартный номер» для форм авто.
class PlateModeSwitch extends StatelessWidget {
  const PlateModeSwitch({
    super.key,
    required this.value,
    required this.onChanged,
  });

  final bool value;
  final ValueChanged<bool> onChanged;

  @override
  Widget build(BuildContext context) => CupertinoListTile(
    padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 8),
    title: const Text('Нестандартный номер'),
    subtitle: const Text('Прицеп, мотоцикл, иностранный'),
    trailing: CupertinoSwitch(value: value, onChanged: onChanged),
  );
}
