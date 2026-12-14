import 'package:cupertino_ui/cupertino_ui.dart';

import '../../../core/widgets/safe_action.dart';
import '../../../core/widgets/ui_kit.dart';
import '../shop_profile.dart';

/// Реквизиты автосервиса: печатаются в шапке заказ-наряда.
class ShopProfilePage extends StatefulWidget {
  const ShopProfilePage({super.key});

  @override
  State<ShopProfilePage> createState() => _ShopProfilePageState();
}

class _ShopProfilePageState extends State<ShopProfilePage> {
  final _name = TextEditingController();
  final _phone = TextEditingController();
  final _address = TextEditingController();
  bool _loaded = false;

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() async {
    final profile = await ShopProfileStorage.load();
    if (!mounted) return;
    setState(() {
      _name.text = profile.name;
      _phone.text = profile.phone;
      _address.text = profile.address;
      _loaded = true;
    });
  }

  @override
  void dispose() {
    _name.dispose();
    _phone.dispose();
    _address.dispose();
    super.dispose();
  }

  Future<void> _save() async {
    final ok = await runSafely(
      context,
      () => ShopProfileStorage.save(
        ShopProfile(
          name: _name.text.trim(),
          phone: _phone.text.trim(),
          address: _address.text.trim(),
        ),
      ),
      title: 'Не удалось сохранить',
    );
    if (ok && mounted) Navigator.pop(context);
  }

  Widget _field(
    TextEditingController controller,
    String placeholder, {
    TextInputType? keyboardType,
  }) => Padding(
    padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 6),
    child: CupertinoTextField(
      controller: controller,
      placeholder: placeholder,
      keyboardType: keyboardType,
      padding: const EdgeInsets.all(14),
    ),
  );

  @override
  Widget build(BuildContext context) => AppPage(
    title: 'Реквизиты сервиса',
    children: [
      const Hint('Эти данные печатаются в шапке заказ-наряда.'),
      if (!_loaded)
        const Loading()
      else ...[
        _field(_name, 'Название автосервиса'),
        _field(_phone, 'Телефон', keyboardType: TextInputType.phone),
        _field(_address, 'Адрес'),
        Padding(
          padding: const EdgeInsets.fromLTRB(20, 16, 20, 0),
          child: CupertinoButton.filled(
            onPressed: _save,
            child: const Text('Сохранить'),
          ),
        ),
      ],
    ],
  );
}
