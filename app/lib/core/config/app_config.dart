import '../l10n/l10n.dart';
/// Build-time configuration. Override with --dart-define, e.g.
///   flutter run --dart-define=API_BASE_URL=http://localhost:8080
class AppConfig {
  const AppConfig._();

  static const apiBaseUrl = String.fromEnvironment(
    'API_BASE_URL',
    defaultValue: 'https://api.warrantra.com',
  );

  /// Native Google sign-in (leave empty until Google is enabled in Supabase Auth).
  /// Supabase Realtime for live updates. The anon key is public by design;
  /// row-level security decides what each signed-in person receives.
  static const supabaseUrl = String.fromEnvironment('SUPABASE_URL');
  static const supabaseAnonKey = String.fromEnvironment('SUPABASE_ANON_KEY');
  static bool get liveUpdatesConfigured => supabaseUrl.isNotEmpty && supabaseAnonKey.isNotEmpty;

  static const googleIosClientId = String.fromEnvironment('GOOGLE_IOS_CLIENT_ID');
  static const googleServerClientId = String.fromEnvironment('GOOGLE_SERVER_CLIENT_ID');

  /// Apple sign-in is available on iOS once Apple is enabled in Supabase Auth.
  static const appleSignInEnabled = bool.fromEnvironment('APPLE_SIGN_IN', defaultValue: true);

  /// Current AI consent text version shown on the consent screen.
  static const aiConsentVersion = 'v1';

  static const supportEmail = 'support@warrantra.com';
  static const webDeletionUrl = 'https://api.warrantra.com/account-deletion';
  static const websiteUrl = 'https://warrantra.com';

  /// The website's legal pages, in the app's language (paths match website/build.mjs).
  static String get privacyUrl => _legal('/privacy', '/fr/confidentialite', '/de/datenschutz');
  static String get termsUrl => _legal('/terms', '/fr/conditions', '/de/agb');
  static String get imprintUrl => _legal('/imprint', '/fr/mentions-legales', '/de/impressum');

  static String _legal(String en, String fr, String de) =>
      websiteUrl + switch (L10n.lang) { AppLang.fr => fr, AppLang.de => de, AppLang.en => en };

  /// Upload limits mirrored from the backend for early, friendly validation.
  /// Inbound email (receipt forwarding) needs the mail domain and provider set up.
  /// Until then the feature is shown as coming soon. Build with EMAIL_FORWARDING=true.
  static const emailForwardingLive = bool.fromEnvironment('EMAIL_FORWARDING');

  static const maxFileBytes = 10 * 1024 * 1024;
  static const allowedMime = {'image/jpeg', 'image/png', 'image/webp', 'image/heic', 'image/heif', 'application/pdf'};
}
