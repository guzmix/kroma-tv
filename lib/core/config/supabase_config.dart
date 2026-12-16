import 'package:shared_preferences/shared_preferences.dart';

/// Holds the Supabase project endpoint and anon key used for optional
/// passwordless Email OTP accounts and cross-device cloud sync.
///
/// Values can be baked into release builds via `--dart-define`:
/// ```
/// flutter build windows --dart-define=SUPABASE_URL=https://xxx.supabase.co --dart-define=SUPABASE_ANON_KEY=...
/// ```
/// or configured at runtime from the Account dialog (saved in SharedPreferences).
class SupabaseConfig {
  static const String _defaultUrl = 'https://kwdsxzdeigmvjfbbdunq.supabase.co';
  static const String _defaultPublishableKey =
      'sb_publishable_-hjiEo-nfETzCjg4TiLxdA_Dpjoutzq';

  static const String envUrl = String.fromEnvironment(
    'SUPABASE_URL',
    defaultValue: _defaultUrl,
  );
  static const String envAnonKey = String.fromEnvironment(
    'SUPABASE_ANON_KEY',
    defaultValue: _defaultPublishableKey,
  );

  static const String _prefUrlKey = 'kroma_supabase_url';
  static const String _prefAnonKeyKey = 'kroma_supabase_anon_key';

  final String url;
  final String anonKey;

  const SupabaseConfig({
    required this.url,
    required this.anonKey,
  });

  bool get isConfigured =>
      normalizedUrl.startsWith('https://') && anonKey.trim().isNotEmpty;

  String get normalizedUrl {
    final trimmed = url.trim();
    if (trimmed.endsWith('/')) {
      return trimmed.substring(0, trimmed.length - 1);
    }
    return trimmed;
  }

  static bool get hasCompileTimeConfig =>
      envUrl.trim().startsWith('https://') && envAnonKey.trim().isNotEmpty;

  static Future<SupabaseConfig> load() async {
    if (hasCompileTimeConfig) {
      return SupabaseConfig(
        url: envUrl.trim(),
        anonKey: envAnonKey.trim(),
      );
    }
    final prefs = await SharedPreferences.getInstance();
    return SupabaseConfig(
      url: prefs.getString(_prefUrlKey) ?? '',
      anonKey: prefs.getString(_prefAnonKeyKey) ?? '',
    );
  }

  static Future<void> saveOverride({
    required String url,
    required String anonKey,
  }) async {
    final prefs = await SharedPreferences.getInstance();
    await prefs.setString(_prefUrlKey, url.trim());
    await prefs.setString(_prefAnonKeyKey, anonKey.trim());
  }

  static Future<void> clearOverride() async {
    final prefs = await SharedPreferences.getInstance();
    await prefs.remove(_prefUrlKey);
    await prefs.remove(_prefAnonKeyKey);
  }
}
