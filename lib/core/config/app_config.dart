/// Адрес и публичный (publishable) ключ облачного проекта Supabase.
/// Значения можно заменить при сборке:
/// flutter build apk --dart-define=SUPABASE_URL=... --dart-define=SUPABASE_KEY=...
class AppConfig {
  AppConfig._();

  static const supabaseUrl = String.fromEnvironment(
    'SUPABASE_URL',
    defaultValue: 'https://faviebzmzupagbydyism.supabase.co',
  );
  static const supabaseKey = String.fromEnvironment(
    'SUPABASE_KEY',
    defaultValue: 'sb_publishable_r8DYzjs9seF8jHNuN98YfQ_KQ93bPMM',
  );

  static bool get syncConfigured =>
      supabaseUrl.isNotEmpty && supabaseKey.isNotEmpty;
}
