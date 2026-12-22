import 'package:supabase_flutter/supabase_flutter.dart';

/// Server settings compiled into the app with `--dart-define-from-file`.
/// The anon key is public by design (it is also compiled into the PrimeSecure
/// agent); security comes from RLS and the server functions' own checks.
class PrimeConfig {
  static const supabaseUrl = String.fromEnvironment('PRIME_SUPABASE_URL');
  static const supabaseAnonKey = String.fromEnvironment('PRIME_SUPABASE_ANON_KEY');

  static bool get isConfigured => supabaseUrl.isNotEmpty && supabaseAnonKey.isNotEmpty;

  /// Starts Supabase. The session is kept on the phone, so a signed-in user
  /// stays signed in while offline; tokens refresh when the network returns.
  static Future<void> initialize() async {
    if (!isConfigured) return;
    // publishableKey accepts the legacy anon JWT that the self-hosted server issues.
    await Supabase.initialize(url: supabaseUrl, publishableKey: supabaseAnonKey);
  }
}
