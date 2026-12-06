/**
 * Accounts & identity. Supabase Auth issues sessions; this service wraps the
 * flows the mobile app needs, and enforces that a new provider identity never
 * merges into an existing account by email alone (see guard_identity_linking).
 */
import { env } from '../config/env.js';
import { logger } from '../lib/logger.js';
import { AppError, badRequest, check, unauthorized } from '../lib/errors.js';
import { freshAnonClient, serviceClient, type Db } from '../lib/supabase.js';
import { userHasVerifiedFactor } from './mfa.service.js';
import { audit } from './ops.service.js';

const sessionView = (session: { access_token: string; refresh_token: string; expires_at?: number; expires_in?: number } | null) =>
  session
    ? { access_token: session.access_token, refresh_token: session.refresh_token, expires_at: session.expires_at, expires_in: session.expires_in }
    : null;

function authError(err: { message?: string; status?: number; code?: string } | null, provider?: 'google' | 'apple'): never {
  const msg = err?.message ?? '';
  if (/identity_link_requires_explicit_intent|Database error/i.test(msg)) {
    throw new AppError(409, 'account_exists_use_original_sign_in',
      'An account already uses this email. Sign in with your original method, then link this provider in Settings.');
  }
  // Right password, address not confirmed yet: say so (the password proved ownership,
  // so this reveals nothing to someone guessing).
  if (err?.code === 'email_not_confirmed' || /email not confirmed/i.test(msg)) {
    throw new AppError(403, 'email_not_confirmed', 'Confirm your email first. Open the link we sent you, or send a new one.');
  }
  if (provider && (err?.status === 400 || err?.status === 401 || err?.status === 422)) {
    const name = provider === 'google' ? 'Google' : 'Apple';
    throw unauthorized('provider_token_invalid', `${name} sign-in didn't go through. Try again, or use email.`);
  }
  if (err?.status === 400 || err?.status === 401 || err?.status === 422) {
    // Generic message — never reveal whether an email is registered.
    throw unauthorized('invalid_credentials', 'Email or password is incorrect');
  }
  if (err?.status === 429) throw new AppError(429, 'rate_limited', 'Too many attempts; try again later');
  // Supabase verified the provider token, then tried to add the identity to the
  // existing account with that email; guard_identity_linking refused (no link
  // intent). Supabase reports this only as a generic 500 "unexpected_failure".
  if (provider && (err?.status === 500 || err?.code === 'unexpected_failure')) {
    const name = provider === 'google' ? 'Google' : 'Apple';
    throw new AppError(409, 'account_exists_use_original_sign_in',
      `An account already uses this ${name} email. Sign in with your email and password, then add ${name} in Settings → Sign-in methods.`);
  }
  throw new AppError(502, 'auth_provider_error', 'Authentication service error');
}

export async function signUp(input: { email: string; password: string; display_name?: string; acquisition_channel?: string; referral_code?: string; locale?: 'en' | 'fr' | 'de' }) {
  const client = freshAnonClient();
  const { data, error } = await client.auth.signUp({
    email: input.email,
    password: input.password,
    // locale picks the language of Supabase's confirmation and reset emails (template conditions on .Data.locale).
    options: { emailRedirectTo: env().AUTH_REDIRECT_URL, data: { locale: input.locale ?? 'en' } },
  });
  if (error) {
    if (/already registered|exists/i.test(error.message)) {
      // Same response as success to avoid account enumeration.
      return { user_id: null, session: null, email_confirmation_required: true };
    }
    authError(error);
  }
  if (data.user) {
    await serviceClient()
      .from('profiles')
      .update({
        display_name: input.display_name ?? null,
        acquisition_channel: input.acquisition_channel ?? null,
        referral_code: input.referral_code ?? null,
        locale: input.locale ?? 'en',
      })
      .eq('id', data.user.id);
    await audit({ actorType: 'user', actorId: data.user.id, action: 'account.signup', targetType: 'user', targetId: data.user.id });
  }
  return { user_id: data.user?.id ?? null, session: sessionView(data.session), email_confirmation_required: !data.session };
}

export async function signInWithPassword(email: string, password: string) {
  const { data, error } = await freshAnonClient().auth.signInWithPassword({ email, password });
  if (error) authError(error);
  return { user_id: data.user?.id, session: sessionView(data.session), mfa_required: userHasVerifiedFactor(data.user) };
}

/** Native Google / Apple sign-in: exchange the provider ID token for a Supabase session. */
/**
 * Email claim of a provider ID token, read without verifying it. Only used to
 * refuse early; Supabase still verifies the token before any session is made.
 */
export function idTokenEmail(idToken: string): string | null {
  try {
    const payload = JSON.parse(Buffer.from(idToken.split('.')[1] ?? '', 'base64url').toString('utf8')) as { email?: unknown };
    return typeof payload.email === 'string' && payload.email.includes('@') ? payload.email.trim().toLowerCase() : null;
  } catch {
    return null;
  }
}

export async function signInWithIdToken(input: {
  provider: 'google' | 'apple';
  id_token: string;
  nonce?: string;
  access_token?: string;
  intent?: 'sign_in' | 'sign_up';
}) {
  // "Continue with Google" on the Sign in screen must not create an account.
  if (input.intent === 'sign_in') {
    const email = idTokenEmail(input.id_token);
    if (email) {
      const rows = check(await serviceClient().from('profiles').select('id').eq('email', email).limit(1)) as unknown[];
      if (rows.length === 0) {
        const name = input.provider === 'google' ? 'Google' : 'Apple';
        throw new AppError(404, 'no_account_for_provider_email',
          `No Warrantra account uses ${email} yet. Tap Create account and choose Continue with ${name} to sign up.`);
      }
    }
  }
  const { data, error } = await freshAnonClient().auth.signInWithIdToken({
    provider: input.provider,
    token: input.id_token,
    nonce: input.nonce,
    access_token: input.access_token,
  });
  if (error) authError(error, input.provider);
  return { user_id: data.user?.id, session: sessionView(data.session), mfa_required: userHasVerifiedFactor(data.user) };
}

export async function refresh(refreshToken: string) {
  const { data, error } = await freshAnonClient().auth.refreshSession({ refresh_token: refreshToken });
  if (error || !data.session) throw unauthorized('invalid_refresh_token', 'Please sign in again');
  return { session: sessionView(data.session) };
}

/** Signs out the current session server-side (the client must also clear its private cache). */
export async function signOut(accessToken: string, scope: 'local' | 'global' = 'local') {
  const { error } = await serviceClient().auth.admin.signOut(accessToken, scope);
  if (error && error.status !== 401 && error.status !== 404) authError(error);
  return { signed_out: true, clear_local_cache: true };
}

/**
 * Email links carry a one-time token_hash (see the Supabase email templates).
 * The app (or the web page, on a computer) sends it here: a sign-up link
 * confirms the email and signs in; a recovery link signs in so a new password
 * can be set.
 */
export async function verifyEmailLink(tokenHash: string, type: 'signup' | 'email' | 'recovery') {
  const { data, error } = await freshAnonClient().auth.verifyOtp({ token_hash: tokenHash, type });
  if (error) {
    const msg = String(error.message ?? '');
    if (/expired|invalid|not found/i.test(msg) || (error as { status?: number }).status === 403) {
      throw new AppError(410, 'link_expired', type === 'recovery'
        ? 'This reset link has expired or was already used. Request a new one.'
        : 'This link has expired or was already used. Sign in, or send a new link.');
    }
    authError(error);
  }
  return { user_id: data.user?.id ?? null, email: data.user?.email ?? null, type, session: sessionView(data.session), mfa_required: userHasVerifiedFactor(data.user) };
}

/** Sends the sign-up confirmation email again. Same answer whether or not the address exists. */
export async function resendConfirmation(email: string) {
  await freshAnonClient().auth.resend({ type: 'signup', email, options: { emailRedirectTo: env().AUTH_REDIRECT_URL } });
  return { sent: true };
}

export async function sendPasswordReset(email: string) {
  await freshAnonClient().auth.resetPasswordForEmail(email, { redirectTo: env().PASSWORD_RESET_REDIRECT_URL });
  // Always the same response (no enumeration).
  return { sent: true };
}

export async function updatePassword(userId: string, password: string) {
  const { error } = await serviceClient().auth.admin.updateUserById(userId, { password });
  if (error) {
    if (/weak|short|password/i.test(error.message)) throw badRequest('weak_password', 'Choose a stronger password');
    authError(error);
  }
  await audit({ actorType: 'user', actorId: userId, action: 'account.password_changed', targetType: 'user', targetId: userId });
  return { updated: true };
}

/** Records an explicit link intent; the client then calls supabase.auth.linkIdentity(). */
export async function requestIdentityLink(db: Db, userId: string, provider: string) {
  const expiresAt = check(await db.rpc('request_identity_link', { p_provider: provider }));
  await audit({ actorType: 'user', actorId: userId, action: 'account.identity_link_requested', metadata: { provider } });
  return { provider, expires_at: expiresAt, next_step: 'Call linkIdentity in the app within 10 minutes.' };
}

export async function listIdentities(userId: string) {
  const { data, error } = await serviceClient().auth.admin.getUserById(userId);
  if (error) authError(error);
  return (data.user?.identities ?? []).map((i) => ({ provider: i.provider, created_at: i.created_at, last_sign_in_at: i.last_sign_in_at }));
}

export async function recordAiConsent(userId: string, granted: boolean, version: string) {
  check(
    await serviceClient()
      .from('profiles')
      .update({ ai_processing_consent_at: granted ? new Date().toISOString() : null, ai_consent_version: granted ? version : null })
      .eq('id', userId),
  );
  await audit({ actorType: 'user', actorId: userId, action: granted ? 'consent.ai_granted' : 'consent.ai_withdrawn', metadata: { version } });
  return { ai_processing_consent: granted, consent_version: granted ? version : null };
}

/** Keeps the language of Supabase's auth emails in step with the app language. Best effort. */
export async function setAuthLocale(userId: string, locale: 'en' | 'fr' | 'de') {
  const { data } = await serviceClient().auth.admin.getUserById(userId);
  const meta = (data.user?.user_metadata ?? {}) as Record<string, unknown>;
  if (meta.locale === locale) return;
  const { error } = await serviceClient().auth.admin.updateUserById(userId, { user_metadata: { ...meta, locale } });
  if (error) logger.warn({ err: error.message }, 'auth locale not updated');
}
