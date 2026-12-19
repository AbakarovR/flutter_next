import 'package:cupertino_ui/cupertino_ui.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:supabase_flutter/supabase_flutter.dart'
    show AuthException, PostgrestException, SupabaseClient;
import 'sync_section.dart';
import '../../../core/config/app_config.dart';
import '../../../core/utils/error_log.dart';
import '../../../core/widgets/form_row.dart';
import '../../../core/widgets/ui_kit.dart';
import '../auth_providers.dart';

class SyncPage extends ConsumerStatefulWidget {
  const SyncPage({super.key});

  @override
  ConsumerState<SyncPage> createState() => _SyncPageState();
}

class _SyncPageState extends ConsumerState<SyncPage> {
  final _email = TextEditingController();
  final _password = TextEditingController();
  final _workshopName = TextEditingController();
  bool _busy = false;
  String? _message;
  bool _isError = false;

  @override
  void dispose() {
    _email.dispose();
    _password.dispose();
    _workshopName.dispose();
    super.dispose();
  }

  void _show(String text, {bool error = false}) {
    if (!mounted) return;
    setState(() {
      _message = text;
      _isError = error;
    });
  }

  Future<SupabaseClient> _client() async {
    final client = await SupabaseGateway.client();
    if (client == null) throw StateError('Облако недоступно');
    return client;
  }

  /// Выполняет действие с индикатором занятости и понятным текстом ошибки.
  Future<void> _run(Future<void> Function() action) async {
    if (_busy) return;
    setState(() {
      _busy = true;
      _message = null;
    });
    try {
      await action();
    } on AuthException catch (error) {
      _show(_authText(error), error: true);
    } on PostgrestException catch (error) {
      _show('Сервер отклонил запрос: ${error.message}', error: true);
    } catch (error, stack) {
      await ErrorLog.write(error, stack);
      _show(
        'Нет связи с сервером. Проверьте интернет (и VPN, если он нужен).',
        error: true,
      );
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  String _authText(AuthException error) {
    final text = error.message.toLowerCase();
    if (text.contains('invalid login')) return 'Неверная почта или пароль.';
    if (text.contains('already registered')) {
      return 'Эта почта уже зарегистрирована. Нажмите «Войти».';
    }
    if (text.contains('not confirmed')) {
      return 'Почта не подтверждена. Перейдите по ссылке из письма.';
    }
    if (text.contains('at least')) {
      return 'Пароль слишком короткий: нужно минимум 6 символов.';
    }
    if (text.contains('rate limit')) {
      return 'Слишком много попыток. Подождите и повторите.';
    }
    if (text.contains('valid email') || text.contains('invalid format')) {
      return 'Проверьте адрес почты.';
    }
    return 'Вход не выполнен: ${error.message}';
  }

  bool _validCredentials() {
    final email = _email.text.trim();
    if (!email.contains('@') || email.length < 5) {
      _show('Введите адрес почты.', error: true);
      return false;
    }
    if (_password.text.length < 6) {
      _show('Пароль: минимум 6 символов.', error: true);
      return false;
    }
    return true;
  }

  Future<void> _signIn() async {
    if (!_validCredentials()) return;
    await _run(() async {
      final client = await _client();
      await client.auth.signInWithPassword(
        email: _email.text.trim(),
        password: _password.text,
      );
    });
  }

  Future<void> _signUp() async {
    if (!_validCredentials()) return;
    await _run(() async {
      final client = await _client();
      final result = await client.auth.signUp(
        email: _email.text.trim(),
        password: _password.text,
      );
      if (result.session == null) {
        _show(
          'Аккаунт создан, но сервер просит подтвердить почту. Откройте '
          'письмо, перейдите по ссылке и нажмите «Войти».',
        );
      }
    });
  }

  Future<void> _signOut() => _run(() async {
    final client = await _client();
    await client.auth.signOut();
  });

  Future<void> _createWorkshop() async {
    final name = _workshopName.text.trim();
    if (name.isEmpty) {
      _show('Введите название мастерской.', error: true);
      return;
    }
    await _run(() async {
      final client = await _client();
      await client.rpc('create_workshop', params: {'p_name': name});
      ref.invalidate(workshopProvider);
    });
  }

  List<Widget> _signedOut() => [
    const Hint(
      'Вход нужен только для синхронизации между устройствами. '
      'Без входа приложение работает как обычно.',
    ),
    LiquidSection(
      children: [
        FormRow(
          label: 'Почта',
          controller: _email,
          keyboardType: TextInputType.emailAddress,
        ),
        FormRow(label: 'Пароль', controller: _password, obscureText: true),
      ],
    ),
    LiquidSection(
      children: [
        CupertinoListTile(
          leading: const Icon(CupertinoIcons.person_crop_circle),
          title: const Text('Войти'),
          trailing: const CupertinoListTileChevron(),
          onTap: _busy ? null : _signIn,
        ),
        CupertinoListTile(
          leading: const Icon(CupertinoIcons.person_crop_circle_badge_plus),
          title: const Text('Создать аккаунт'),
          subtitle: const Text('Почта и пароль из полей выше'),
          trailing: const CupertinoListTileChevron(),
          onTap: _busy ? null : _signUp,
        ),
      ],
    ),
  ];

  List<Widget> _signedIn(String email) {
    final workshop = ref.watch(workshopProvider);
    return [
      LiquidSection(
        header: const Text('Аккаунт'),
        children: [
          CupertinoListTile(
            leading: const Icon(CupertinoIcons.mail),
            title: Text(email.isEmpty ? 'Вы вошли' : email),
          ),
          CupertinoListTile(
            leading: const Icon(CupertinoIcons.square_arrow_right),
            title: const Text('Выйти'),
            subtitle: const Text('Данные на этом устройстве останутся'),
            onTap: _busy ? null : _signOut,
          ),
        ],
      ),
      ...workshop.when(
        loading: () => [const Loading()],
        error: (_, _) => [
          const Hint('Не удалось получить данные мастерской. Нет связи?'),
        ],
        data: (shop) => shop == null
            ? [
                const Hint(
                  'У аккаунта ещё нет мастерской. Создайте её: к ней '
                  'позже подключатся все ваши устройства.',
                ),
                LiquidSection(
                  children: [
                    FormRow(
                      label: 'Название',
                      controller: _workshopName,
                      placeholder: 'Например, Масло на Мира',
                      capitalization: TextCapitalization.sentences,
                    ),
                  ],
                ),
                LiquidSection(
                  children: [
                    CupertinoListTile(
                      leading: const Icon(CupertinoIcons.building_2_fill),
                      title: const Text('Создать мастерскую'),
                      trailing: const CupertinoListTileChevron(),
                      onTap: _busy ? null : _createWorkshop,
                    ),
                  ],
                ),
              ]
            : [
                LiquidSection(
                  header: const Text('Мастерская'),
                  children: [
                    CupertinoListTile(
                      leading: const Icon(CupertinoIcons.building_2_fill),
                      title: Text(shop.name),
                      subtitle: Text(
                        shop.role == 'owner' ? 'Владелец' : shop.role,
                      ),
                    ),
                  ],
                ),
              ],
      ),
    ];
  }

  @override
  Widget build(BuildContext context) {
    final session = ref.watch(sessionProvider);
    return AppPage(
      title: 'Синхронизация',
      children: [
        if (!AppConfig.syncConfigured)
          const Hint('Облако не настроено в этой сборке.')
        else
          ...session.when(
            loading: () => [const Loading()],
            error: (_, _) => [const Hint('Нет связи с сервером.')],
            data: (s) =>
                s == null ? _signedOut() : _signedIn(s.user.email ?? ''),
          ),
        if (AppConfig.syncConfigured && session.value != null)
          const SyncSection(),
        if (_busy) const Loading(),
        if (_message != null)
          Padding(
            padding: const EdgeInsets.symmetric(horizontal: 24, vertical: 8),
            child: Text(
              _message!,
              textAlign: TextAlign.center,
              style: TextStyle(
                fontSize: 14,
                color: _isError
                    ? CupertinoColors.systemRed.resolveFrom(context)
                    : CupertinoColors.systemGreen.resolveFrom(context),
              ),
            ),
          ),
      ],
    );
  }
}
