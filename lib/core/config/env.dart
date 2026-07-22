/// Build-time configuration, supplied via `--dart-define` (never committed).
///
/// Example:
/// ```
/// flutter run -d windows \
///   --dart-define=SUPABASE_URL=https://xxxx.supabase.co \
///   --dart-define=SUPABASE_ANON_KEY=eyJ... \
///   --dart-define=POWERSYNC_URL=https://xxxx.powersync.journeyapps.com
/// ```
class Env {
  const Env._();

  static const supabaseUrl = String.fromEnvironment('SUPABASE_URL');
  static const supabaseAnonKey = String.fromEnvironment('SUPABASE_ANON_KEY');
  static const powerSyncUrl = String.fromEnvironment('POWERSYNC_URL');

  /// True only when all three backend endpoints are provided. When false the app
  /// can still run fully offline against the local DB; sync stays disabled.
  static bool get isConfigured =>
      supabaseUrl.isNotEmpty &&
      supabaseAnonKey.isNotEmpty &&
      powerSyncUrl.isNotEmpty;
}
