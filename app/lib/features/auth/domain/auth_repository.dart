// Auth domain: contracts only, no framework or HTTP types.
import '../../../core/errors/failure.dart';

enum SocialProvider { apple, google }

/// "Continue with Google/Apple" found an existing account with the same email
/// that doesn't have this sign-in method yet. Accounts are never merged
/// silently, so the owner confirms with the account's password; [pending]
/// keeps the provider pick so the account chooser doesn't open twice.
class AccountLinkRequired extends Failure {
  const AccountLinkRequired({required this.provider, required this.email, required this.pending})
      : super('account_exists_use_original_sign_in', 'An account already uses this email.');
  final SocialProvider provider;
  final String email;
  final Object pending;
}

class SignUpResult {
  const SignUpResult({required this.signedIn, required this.emailConfirmationRequired});
  final bool signedIn;
  final bool emailConfirmationRequired;
}

/// Two-factor authentication state of the signed-in account.
class MfaStatus {
  const MfaStatus({required this.enabled, required this.backupCodesRemaining});
  final bool enabled;
  final int backupCodesRemaining;
}

/// A new authenticator secret, before the first code confirms it.
class MfaEnrollment {
  const MfaEnrollment({required this.factorId, required this.qrSvg, required this.secret, required this.uri});
  final String factorId;
  final String qrSvg;
  final String secret;
  /// otpauth:// link that opens an authenticator app directly.
  final String uri;
}

abstract interface class AuthRepository {
  /// True when a stored session exists (it may still be refreshed on first use).
  Future<bool> hasSession();
  Future<void> signIn({required String email, required String password});
  Future<SignUpResult> signUp({required String email, required String password, String? displayName});
  /// Continue with Google/Apple. With [signUp] false (the Sign in screen) the
  /// server refuses emails that have no account (`no_account_for_provider_email`).
  Future<void> signInWithProvider(SocialProvider provider, {bool signUp = false});
  Future<void> sendPasswordReset(String email);
  /// Opens an email link (sign-up confirmation or password reset) and signs in with it.
  Future<void> verifyEmailLink(String tokenHash, String type);
  /// Sets a new password for the signed-in account (after a reset link).
  Future<void> setPassword(String password);
  /// Sends the sign-up confirmation email again.
  Future<void> resendConfirmation(String email);

  /// Sign-in methods on the signed-in account: 'email', 'google', 'apple'.
  Future<List<String>> identities();

  /// Adds Google or Apple to the signed-in account. The server only allows this
  /// shortly after a sign-in (throws `reauthentication_required` otherwise).
  Future<void> linkProvider(SocialProvider provider, {required String accountEmail});

  /// Confirms it's still you with Google or Apple (for accounts without a
  /// password). Fails without changing the session if a different account is picked.
  Future<void> reauthenticateWithProvider(SocialProvider provider, {required String userId});

  /// Signs in to the existing account with its password, then adds the
  /// provider from [AccountLinkRequired] and finishes signing in.
  Future<void> signInAndLink(AccountLinkRequired link, String password);

  // Two-factor authentication (authenticator app + one-time backup codes).
  Future<MfaStatus> mfaStatus();
  /// Needs a recent sign-in (throws `reauthentication_required` otherwise).
  Future<MfaEnrollment> startMfaSetup();
  /// The first code turns 2FA on. Returns the backup codes (shown once).
  Future<List<String>> confirmMfaSetup(String factorId, String code);
  /// The code step after signing in.
  Future<void> verifyMfa(String code);
  /// Signs in with a backup code, which turns 2FA off.
  Future<void> useBackupCode(String code);
  /// Replaces the backup codes; needs a current authenticator code.
  Future<List<String>> newBackupCodes(String code);
  /// Turns 2FA off with an authenticator code or a backup code.
  Future<void> disableMfa({String? code, String? backupCode});

  /// Signs out on the server and clears every token on this device.
  Future<void> signOut();
}
