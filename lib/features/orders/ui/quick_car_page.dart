import 'package:cupertino_ui/cupertino_ui.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../core/utils/plate.dart';
import '../../../core/widgets/form_row.dart';
import '../../../core/widgets/plate_badge.dart';
import '../../../core/widgets/ui_kit.dart';
import '../../clients/data/quick_create.dart';
import '../../clients/client_validation.dart';
import '../../../core/widgets/save_guard.dart';
import '../../../core/widgets/plate_mode_switch.dart';
import '../../clients/providers.dart';

/// Результат: кого и какую машину создали.
class NewCar {
  const NewCar(this.clientId, this.vehicleId, this.mileage);
  final String clientId;
  final String vehicleId;
  final int mileage;
}

/// Быстрое создание клиента и машины прямо из «Нового заказа».
/// [initialQuery] — то, что искали: цифры считаем номером, остальное именем.
class QuickCarPage extends ConsumerStatefulWidget {
  const QuickCarPage({super.key, this.initialQuery = ''});
  final String initialQuery;

  @override
  ConsumerState<QuickCarPage> createState() => _QuickCarPageState();
}

class _QuickCarPageState extends ConsumerState<QuickCarPage>
    with SaveGuard<QuickCarPage> {
  bool get _looksLikePlate => RegExp(r'\d').hasMatch(widget.initialQuery);

  late final _name = TextEditingController(
    text: _looksLikePlate ? null : widget.initialQuery.trim(),
  );
  late final _plate = TextEditingController(
    text: _looksLikePlate ? normalizePlate(widget.initialQuery) : null,
  );
  final _phone = TextEditingController();
  final _brand = TextEditingController();
  final _model = TextEditingController();
  final _mileage = TextEditingController();
  String? _error;
  bool _anyPlate = false;

  @override
  void dispose() {
    for (final c in [_name, _plate, _phone, _brand, _model, _mileage]) {
      c.dispose();
    }
    super.dispose();
  }

  Future<void> _save() => guarded(() async {
    final nameError = ClientValidation.validateName(_name.text);
    if (nameError != null) {
      setState(() => _error = nameError);
      return;
    }
    final plate = normalizePlate(_plate.text);
    if (!isValidPlate(plate, anyFormat: _anyPlate)) {
      setState(
        () => _error = _anyPlate
            ? 'Номер: 3–12 букв и цифр'
            : 'Введите госномер в формате А123ВС77',
      );
      return;
    }
    final brandError = ClientValidation.validateVehicleName(
      _brand.text,
      'марку автомобиля',
    );
    if (brandError != null) {
      setState(() => _error = brandError);
      return;
    }
    final modelError = ClientValidation.validateVehicleName(
      _model.text,
      'модель автомобиля',
    );
    if (modelError != null) {
      setState(() => _error = modelError);
      return;
    }
    final rawPhone = _phone.text.trim();
    final phone = rawPhone.isEmpty
        ? null
        : ClientValidation.normalizePhone(rawPhone);
    if (rawPhone.isNotEmpty && phone == null) {
      setState(() => _error = 'Проверьте телефон: нужно 10 цифр');
      return;
    }
    final kmText = _mileage.text.trim().isEmpty ? '0' : _mileage.text.trim();
    final mileageError = ClientValidation.validateMileage(kmText);
    if (mileageError != null) {
      setState(() => _error = mileageError);
      return;
    }
    final km = int.parse(kmText);

    // Дубль проверяем по базе, а не по снимку списка на экране.
    final repo = ref.read(clientsRepositoryProvider);
    if (await repo.vehiclePlateExists(plate)) {
      if (!mounted) return;
      final clients = ref.read(clientsListProvider).value ?? [];
      final owner = clients
          .where((i) => i.vehicles.any((v) => v.plate == plate))
          .firstOrNull;
      setState(
        () => _error = owner == null
            ? 'Автомобиль $plate уже есть в базе. Выберите его в списке.'
            : 'Автомобиль $plate уже есть у клиента «${owner.client.name}». '
                  'Выберите его в списке.',
      );
      return;
    }

    final ids = await repo.addClientWithVehicle(
      name: ClientValidation.cleanText(_name.text),
      phone: phone,
      plate: plate,
      brand: ClientValidation.cleanText(_brand.text),
      model: ClientValidation.cleanText(_model.text),
      mileage: km,
    );
    if (mounted) {
      Navigator.pop(context, NewCar(ids.clientId, ids.vehicleId, km));
    }
  });

  @override
  Widget build(BuildContext context) => FormPage(
    title: 'Новый клиент и авто',
    onSave: _save,
    error: _error,
    children: [
      LiquidSection(
        header: const Text('Клиент'),
        children: [
          FormRow(
            label: 'Имя',
            controller: _name,
            placeholder: 'Иван Петров',
            capitalization: TextCapitalization.words,
          ),
          FormRow(
            label: 'Телефон',
            controller: _phone,
            placeholder: 'Необязательно',
            keyboardType: TextInputType.phone,
          ),
        ],
      ),
      LiquidSection(
        header: const Text('Госномер'),
        footer: Text(
          _anyPlate
              ? 'Любой номер из букв и цифр.'
              : 'Можно латиницей, программа исправит сама.',
        ),
        children: [
          FormRow(
            label: 'Номер',
            controller: _plate,
            placeholder: _anyPlate ? 'Номер' : 'А123ВС77',
            capitalization: TextCapitalization.characters,
          ),
          PlateModeSwitch(
            value: _anyPlate,
            onChanged: (v) => setState(() => _anyPlate = v),
          ),
          ListenableBuilder(
            listenable: _plate,
            builder: (_, _) => Padding(
              padding: const EdgeInsets.symmetric(vertical: 10),
              child: Center(child: PlateBadge(normalizePlate(_plate.text))),
            ),
          ),
        ],
      ),
      LiquidSection(
        header: const Text('Автомобиль'),
        footer: const Text('Пробег нужен для напоминаний о замене масла.'),
        children: [
          FormRow(
            label: 'Марка',
            controller: _brand,
            placeholder: 'Toyota',
            capitalization: TextCapitalization.words,
          ),
          FormRow(
            label: 'Модель',
            controller: _model,
            placeholder: 'Camry',
            capitalization: TextCapitalization.words,
          ),
          FormRow(
            label: 'Пробег, км',
            controller: _mileage,
            placeholder: '0',
            keyboardType: TextInputType.number,
          ),
        ],
      ),
    ],
  );
}
