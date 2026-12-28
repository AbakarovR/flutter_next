import 'dart:async';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:supabase_flutter/supabase_flutter.dart'
    show Session, Supabase, SupabaseClient;

import '../../core/config/app_config.dart';
import '../../core/utils/error_log.dart';

/// Ленивое подключение к облаку. Приложение работает офлайн как раньше:
/// сюда обращаются только экран синхронизации и (позже) сама синхронизация.
class SupabaseGateway {
  SupabaseGateway._();

  static Future<SupabaseClient?>? _client;

  static Future<SupabaseClient?> client() => _client ??= _connect();

  static Future<SupabaseClient?> _connect() async {
    if (!AppConfig.syncConfigured) return null;
    try {
      await Supabase.initialize(
        url: AppConfig.supabaseUrl,
        publishableKey: AppConfig.supabaseKey,
      ).timeout(const Duration(seconds: 20));
      return Supabase.instance.client;
    } catch (error, stack) {
      _client = null; // позволит повторить попытку
      await ErrorLog.write(error, stack);
      return null;
    }
  }
}

/// Текущий вход: null, если не выполнен.
final sessionProvider = StreamProvider<Session?>((ref) async* {
  final client = await SupabaseGateway.client();
  if (client == null) {
    yield null;
    return;
  }
  yield client.auth.currentSession;
  yield* client.auth.onAuthStateChange.map((state) => state.session);
});

class Workshop {
  const Workshop(this.id, this.name, this.role);
  final String id;
  final String name;
  final String role;
}

/// Мастерская текущего пользователя (пока одна на аккаунт).
/// Успешный ответ храним, пока не изменится сессия.
final workshopProvider = FutureProvider.autoDispose<Workshop?>((ref) async {
  final session = ref.watch(sessionProvider).value;
  if (session == null) return null;

  final link = ref.keepAlive();
  try {
    final client = await SupabaseGateway.client();
    final rows = await client
        ?.from('workshop_members')
        .select('role, workshops(id, name)')
        .order('created_at')
        .limit(1);
    if (rows == null || rows.isEmpty) {
      link.close(); // пустой ответ не запоминаем
      return null;
    }
    final row = rows.first;
    final shop = row['workshops'] as Map<String, dynamic>;
    return Workshop(
      shop['id'] as String,
      shop['name'] as String,
      row['role'] as String,
    );
  } catch (_) {
    link.close(); // ошибку тоже: попробуем заново
    rethrow;
  }
});
