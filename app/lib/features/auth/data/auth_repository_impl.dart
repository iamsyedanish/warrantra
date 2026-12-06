import 'dart:convert';
import 'dart:io';
import 'dart:math';

import 'package:crypto/crypto.dart';
import 'package:google_sign_in/google_sign_in.dart';
import 'package:sign_in_with_apple/sign_in_with_apple.dart';

import '../../../core/config/app_config.dart';
import '../../../core/errors/failure.dart';
import '../../../core/network/api_client.dart';
import '../../../core/storage/secure_store.dart';
import '../domain/auth_repository.dart';
import '../../../core/l10n/l10n.dart';

class AuthRepositoryImpl implements AuthRepository {
  AuthRepositoryImpl(this._api, this._store);
  final ApiClient _api;
  final SecureStore _store;

  Future<void> _saveSession(Json? session) async {
    if (session == null) return;
    await _store.saveTokens(access: session['access_token'] as String, refresh: session['refresh_token'] as String);
  }

  /// Saves a sign-in's session. When the account has 2FA on, the code step
  /// runs before this returns; giving up there puts back the session that was
  /// here before (a re-check inside Settings) or signs out, and throws `cancelled`.
  Future<void> _saveSignIn(Json data) async {
    final session = data['session'] as Json?;
    if (session == null) return;
    if (data['mfa_required'] != true) return _saveSession(session);
    final prevAccess = await _store.accessToken();
    final prevRefresh = await _store.refreshToken();
    await _saveSession(session);
    final gate = _api.onMfaRequired;
    if (gate != null && await gate()) return;
    if (prevAccess != null && prevRefresh != null) {
      await _store.saveTokens(access: prevAccess, refresh: prevRefresh);
    } else {
      await _store.clearTokens();
    }
    throw const Failure('cancelled', '');
  }

  @override
  Future<bool> hasSession() async => (await _store.refreshToken()) != null;

  @override
  Future<void> signIn({required String email, required String password}) async {
    final data = await _api.post<Json>('/auth/sign-in', body: {'email': email.trim(), 'password': password}, auth: false);
    await _saveSignIn(data);
  }

  @override
  Future<SignUpResult> signUp({required String email, required String password, String? displayName}) async {
    final data = await _api.post<Json>('/auth/sign-up',
        body: {'email': email.trim(), 'password': password, if (displayName != null && displayName.isNotEmpty) 'display_name': displayName, 'locale': L10n.lang.code},
        auth: false);
    final session = data['session'] as Json?;
    await _saveSession(session);
    return SignUpResult(signedIn: session != null, emailConfirmationRequired: data['email_confirmation_required'] == true);
  }

  @override
  Future<void> signInWithProvider(SocialProvider provider, {bool signUp = false}) async {
    final t = await _providerToken(provider);
    try {
      await _exchange(provider, t, intent: signUp ? 'sign_up' : 'sign_in');
    } on Failure catch (e) {
      // The email already has an account without this provider. Newer servers
      // say so (409); older ones only report a generic auth_provider_error.
      final existing = e.code == 'account_exists_use_original_sign_in' || e.code == 'auth_provider_error';
      final email = t.$4;
      if (existing && email != null) throw AccountLinkRequired(provider: provider, email: email, pending: t);
      rethrow;
    }
  }

  @override
  Future<void> signInAndLink(AccountLinkRequired link, String password) async {
    await signIn(email: link.email, password: password); // proves ownership; counts as a recent sign-in
    await _api.post<Json>('/auth/identities/link-intent', body: {'provider': link.provider.name});
    await _exchange(link.provider, link.pending as (String, String?, String?, String?));
  }

  @override
  Future<void> reauthenticateWithProvider(SocialProvider provider, {required String userId}) async {
    final (idToken, nonce, accessToken, _) = await _providerToken(provider);
    final data = await _api.post<Json>('/auth/id-token',
        body: {'provider': provider.name, 'id_token': idToken, 'nonce': ?nonce, 'access_token': ?accessToken, 'intent': 'sign_in'},
        auth: false);
    // Only accept the session if it's the same Warrantra account; otherwise keep the current one.
    if (data['user_id'] != userId) {
      final name = provider == SocialProvider.google ? 'Google' : 'Apple';
      throw Failure('reauth_wrong_account', "That $name account isn't the one signed in here. Choose the account you use with Warrantra.");
    }
    await _saveSignIn(data);
  }

  Future<(String, String?, String?, String?)> _providerToken(SocialProvider provider) async => switch (provider) {
        SocialProvider.apple => await _appleToken(),
        SocialProvider.google => await _googleToken(),
      };

  /// Trades the provider's ID token for a Warrantra session.
  /// [intent] 'sign_in' makes the server refuse emails without an account; linking sends none.
  Future<void> _exchange(SocialProvider provider, (String, String?, String?, String?) t, {String? intent}) async {
    final (idToken, nonce, accessToken, _) = t;
    final data = await _api.post<Json>('/auth/id-token',
        body: {'provider': provider.name, 'id_token': idToken, 'nonce': ?nonce, 'access_token': ?accessToken, 'intent': ?intent},
        auth: false);
    await _saveSignIn(data);
  }

  @override
  Future<List<String>> identities() async {
    final rows = await _api.get<List<dynamic>>('/auth/identities');
    return [for (final r in rows) (r as Json)['provider'] as String];
  }

  @override
  Future<void> linkProvider(SocialProvider provider, {required String accountEmail}) async {
    // 1. Pick the provider account first. A different email would start a
    //    separate new Warrantra account instead of linking, so stop here.
    final t = await _providerToken(provider);
    final email = t.$4;
    if (email == null || email.toLowerCase() != accountEmail.toLowerCase()) {
      final name = provider == SocialProvider.google ? 'Google' : 'Apple';
      throw Failure('provider_email_mismatch', 'Choose the $name account for $accountEmail. A different email would start a separate Warrantra account.');
    }
    // 2. Tell the server this account means to add the provider (10-minute window).
    await _api.post<Json>('/auth/identities/link-intent', body: {'provider': provider.name});
    // 3. Signing in with the provider now attaches it to this same account
    //    (Supabase matches the verified email; the intent lets it through).
    await _exchange(provider, t);
  }

  Future<(String, String?, String?, String?)> _appleToken() async {
    if (!Platform.isIOS || !AppConfig.appleSignInEnabled) {
      throw const Failure('provider_unavailable', 'Sign in with Apple is available on iPhone.');
    }
    // The raw nonce goes to Supabase; Apple receives its SHA-256.
    final raw = _randomNonce();
    final credential = await SignInWithApple.getAppleIDCredential(
      scopes: [AppleIDAuthorizationScopes.email, AppleIDAuthorizationScopes.fullName],
      nonce: sha256.convert(utf8.encode(raw)).toString(),
    );
    final token = credential.identityToken;
    if (token == null) throw const Failure('provider_error', 'Apple did not return a sign-in token.');
    return (token, raw, null, credential.email);
  }

  Future<(String, String?, String?, String?)> _googleToken() async {
    if (AppConfig.googleServerClientId.isEmpty) {
      throw const Failure('provider_unavailable', 'Google sign-in is not configured yet. Use email for now.');
    }
    final google = GoogleSignIn.instance;
    await google.initialize(
      clientId: AppConfig.googleIosClientId.isEmpty ? null : AppConfig.googleIosClientId,
      serverClientId: AppConfig.googleServerClientId,
    );
    final GoogleSignInAccount account;
    try {
      account = await google.authenticate();
    } on GoogleSignInException catch (e) {
      throw switch (e.code) {
        GoogleSignInExceptionCode.canceled => const Failure('cancelled', ''),
        GoogleSignInExceptionCode.interrupted => const Failure('provider_error', 'Google sign-in was interrupted. Please try again.'),
        GoogleSignInExceptionCode.uiUnavailable => const Failure('provider_error', 'Google sign-in could not open on this phone. Use email for now.'),
        GoogleSignInExceptionCode.clientConfigurationError || GoogleSignInExceptionCode.providerConfigurationError =>
          Failure('provider_unavailable', "Google sign-in isn't set up for this version yet. Use email for now.${e.description == null ? '' : ' (${e.description})'}"),
        _ => Failure('provider_error', 'Google sign-in failed${e.description == null ? '' : ': ${e.description}'}. Try again, or use email.'),
      };
    }
    final token = account.authentication.idToken;
    if (token == null) throw const Failure('provider_error', 'Google did not return a sign-in token.');
    return (token, null, null, account.email);
  }

  String _randomNonce([int length = 32]) {
    const chars = '0123456789ABCDEFGHIJKLMNOPQRSTUVXYZabcdefghijklmnopqrstuvwxyz-._';
    final r = Random.secure();
    return List.generate(length, (_) => chars[r.nextInt(chars.length)]).join();
  }

  @override
  Future<void> sendPasswordReset(String email) => _api.post<Json>('/auth/password-reset', body: {'email': email.trim()}, auth: false);

  @override
  Future<void> verifyEmailLink(String tokenHash, String type) async {
    final data = await _api.post<Json>('/auth/verify-link', body: {'token_hash': tokenHash, 'type': type}, auth: false);
    await _saveSignIn(data);
  }

  @override
  Future<void> setPassword(String password) => _api.post<Json>('/auth/password', body: {'password': password});

  @override
  Future<void> resendConfirmation(String email) =>
      _api.post<Json>('/auth/resend-confirmation', body: {'email': email.trim()}, auth: false);

  @override
  Future<MfaStatus> mfaStatus() async {
    final d = await _api.get<Json>('/auth/mfa');
    return MfaStatus(enabled: d['enabled'] == true, backupCodesRemaining: (d['backup_codes_remaining'] as num?)?.toInt() ?? 0);
  }

  @override
  Future<MfaEnrollment> startMfaSetup() async {
    final d = await _api.post<Json>('/auth/mfa/enroll');
    return MfaEnrollment(factorId: d['factor_id'] as String, qrSvg: d['qr_code_svg'] as String, secret: d['secret'] as String, uri: d['uri'] as String);
  }

  List<String> _codes(Json d) => [for (final c in (d['backup_codes'] as List? ?? const [])) c as String];

  @override
  Future<List<String>> confirmMfaSetup(String factorId, String code) async {
    final d = await _api.post<Json>('/auth/mfa/enroll/verify', body: {'factor_id': factorId, 'code': code.trim()});
    await _saveSession(d['session'] as Json?);
    return _codes(d);
  }

  @override
  Future<void> verifyMfa(String code) async {
    final d = await _api.post<Json>('/auth/mfa/verify', body: {'code': code.trim()});
    await _saveSession(d['session'] as Json?);
  }

  @override
  Future<void> useBackupCode(String code) => _api.post<Json>('/auth/mfa/backup-code', body: {'code': code.trim()});

  @override
  Future<List<String>> newBackupCodes(String code) async {
    final d = await _api.post<Json>('/auth/mfa/backup-codes', body: {'code': code.trim()});
    await _saveSession(d['session'] as Json?);
    return _codes(d);
  }

  @override
  Future<void> disableMfa({String? code, String? backupCode}) async {
    final d = await _api.post<Json>('/auth/mfa/disable', body: {'code': ?code, 'backup_code': ?backupCode});
    await _saveSession(d['session'] as Json?);
  }

  @override
  Future<void> signOut() async {
    try {
      await _api.post<Json>('/auth/sign-out');
    } catch (_) {
      // Signing out locally must always succeed, even offline.
    }
    await _store.clearTokens();
  }
}
