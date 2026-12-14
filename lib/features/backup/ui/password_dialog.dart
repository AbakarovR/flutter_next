import 'package:cupertino_ui/cupertino_ui.dart';

/// Спрашивает пароль. При [confirmNew] просит ввести его дважды.
/// Возвращает null, если пользователь отказался.
Future<String?> askPassword(BuildContext context, {required bool confirmNew}) =>
    showCupertinoDialog<String>(
      context: context,
      builder: (_) => _PasswordDialog(confirmNew: confirmNew),
    );

class _PasswordDialog extends StatefulWidget {
  const _PasswordDialog({required this.confirmNew});

  final bool confirmNew;

  @override
  State<_PasswordDialog> createState() => _PasswordDialogState();
}

class _PasswordDialogState extends State<_PasswordDialog> {
  final _first = TextEditingController();
  final _second = TextEditingController();
  String? _error;

  @override
  void dispose() {
    _first.dispose();
    _second.dispose();
    super.dispose();
  }

  void _submit() {
    final password = _first.text;
    if (widget.confirmNew) {
      if (password.length < 8) {
        setState(() => _error = 'Пароль должен быть не короче 8 символов.');
        return;
      }
      if (password != _second.text) {
        setState(() => _error = 'Пароли не совпадают.');
        return;
      }
    } else if (password.isEmpty) {
      setState(() => _error = 'Введите пароль.');
      return;
    }
    Navigator.of(context).pop(password);
  }

  @override
  Widget build(BuildContext context) => CupertinoAlertDialog(
    title: Text(widget.confirmNew ? 'Пароль для копии' : 'Пароль от копии'),
    content: Column(
      children: [
        const SizedBox(height: 8),
        if (widget.confirmNew)
          const Text(
            'Без пароля копию не открыть, восстановить его нельзя. '
            'Запишите его в надёжном месте.',
            style: TextStyle(fontSize: 13),
          ),
        const SizedBox(height: 12),
        CupertinoTextField(
          controller: _first,
          obscureText: true,
          autofocus: true,
          placeholder: 'Пароль',
          onSubmitted: widget.confirmNew ? null : (_) => _submit(),
        ),
        if (widget.confirmNew) ...[
          const SizedBox(height: 8),
          CupertinoTextField(
            controller: _second,
            obscureText: true,
            placeholder: 'Повторите пароль',
            onSubmitted: (_) => _submit(),
          ),
        ],
        if (_error != null)
          Padding(
            padding: const EdgeInsets.only(top: 8),
            child: Text(
              _error!,
              style: const TextStyle(
                fontSize: 13,
                color: CupertinoColors.systemRed,
              ),
            ),
          ),
      ],
    ),
    actions: [
      CupertinoDialogAction(
        onPressed: () => Navigator.of(context).pop(),
        child: const Text('Отмена'),
      ),
      CupertinoDialogAction(
        isDefaultAction: true,
        onPressed: _submit,
        child: const Text('Продолжить'),
      ),
    ],
  );
}
