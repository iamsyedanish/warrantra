/**
 * Two-factor authentication: an authenticator app (TOTP, held by Supabase Auth)
 * plus 10 one-time backup codes (only keyed hashes are stored here).
 *
 * Supabase issues an aal2 session once a correct code is entered. While a person
 * has a verified factor, an aal1 session (password or Google only) can reach
 * nothing but the code step: see middleware requireMfa and migration 033.
 *
 * Every call that verifies a code through Supabase returns a NEW session (the old
 * refresh token is rotated), so the app must save the session these return.
 */
import { randomInt } from 'node:crypto';
import { env } from '../config/env.js';
import { brandedHtml } from '../lib/email-html.js';
import { AppError, badRequest, check, conflict, fromDbError, tooMany } from '../lib/errors.js';
import { pepperedHash } from '../lib/crypto.js';
import { t, type MsgKey } from '../lib/i18n.js';
import { logger } from '../lib/logger.js';
import { serviceClient } from '../lib/supabase.js';
import { langOfUser } from './locale.js';
import { sendMail } from './mail.service.js';
import { audit } from './ops.service.js';

export const BACKUP_CODE_COUNT = 10;
export const MAX_FAILURES = 5;
export const LOCK_MINUTES = 15;
/** An accepted authenticator code is refused again for this long (Supabase accepts it for up to 90 s). */
export const USED_CODE_MINUTES = 3;

// No 0/O, 1/I/L, 8/B, 5/S: codes are read off paper and typed by hand.
const ALPHABET = '234679ACDEFGHJKMNPQRTUVWXYZ';

export interface SessionView { access_token: string; refresh_token: string; expires_at?: number; expires_in?: number }

/* ------------------------------------------------------------------ */
/* Backup codes                                                        */
/* ------------------------------------------------------------------ */

/** XXXXX-XXXXX */
export function newBackupCode(): string {
  let s = '';
  for (let i = 0; i < 10; i++) s += ALPHABET[randomInt(ALPHABET.length)];
  return `${s.slice(0, 5)}-${s.slice(5)}`;
}

/** Upper-case, no spaces or dashes; common look-alikes mapped to the alphabet. */
export function normalizeBackupCode(code: string): string {
  return code.toUpperCase().replace(/[\s-]/g, '').replace(/O/g, '0').replace(/[IL]/g, '1');
}

export const looksLikeBackupCode = (code: string) => /^[A-Z0-9]{10}$/.test(normalizeBackupCode(code));

const backupHash = (userId: string, code: string) => pepperedHash(`mfa:${userId}:${normalizeBackupCode(code)}`);

async function replaceBackupCodes(userId: string): Promise<string[]> {
  const codes = Array.from({ length: BACKUP_CODE_COUNT }, newBackupCode);
  const svc = serviceClient();
  check(await svc.from('mfa_backup_codes').delete().eq('user_id', userId));
  check(await svc.from('mfa_backup_codes').insert(codes.map((c) => ({ user_id: userId, code_hash: backupHash(userId, c) }))));
  return codes;
}

/* ------------------------------------------------------------------ */
/* "Is 2FA on?" (cached briefly; the database enforces it regardless)  */
/* ------------------------------------------------------------------ */

const cache = new Map<string, { on: boolean; until: number }>();

export function forgetMfaState(userId: string): void {
  cache.delete(userId);
}

export async function mfaEnabled(userId: string): Promise<boolean> {
  const hit = cache.get(userId);
  if (hit && hit.until > Date.now()) return hit.on;
  const { data, error } = await serviceClient().rpc('mfa_enabled', { p_user_id: userId });
  if (error) throw new AppError(503, 'mfa_check_failed', 'Could not check two-factor status; try again');
  const on = data === true;
  // "On" is cached longer: a stale "off" would only ever let an aal1 token reach
  // the API (the database still refuses it), so keep that window short.
  cache.set(userId, { on, until: Date.now() + (on ? 60_000 : 10_000) });
  if (cache.size > 50_000) cache.clear();
  return on;
}

/* ------------------------------------------------------------------ */
/* Supabase Auth (GoTrue) MFA endpoints, called with the user's token  */
/* ------------------------------------------------------------------ */

async function gotrue<T>(path: string, token: string, body?: unknown): Promise<{ status: number; data: T }> {
  const res = await fetch(`${env().SUPABASE_URL}/auth/v1${path}`, {
    method: 'POST',
    headers: { apikey: env().SUPABASE_ANON_KEY, Authorization: `Bearer ${token}`, 'Content-Type': 'application/json' },
    body: JSON.stringify(body ?? {}),
    signal: AbortSignal.timeout(10_000),
  });
  const data = (await res.json().catch(() => ({}))) as T;
  return { status: res.status, data };
}

interface Factor { id: string; factor_type: string; status: string; created_at?: string; updated_at?: string }

async function factorsOf(userId: string): Promise<Factor[]> {
  const { data, error } = await serviceClient().auth.admin.mfa.listFactors({ userId });
  if (error) throw new AppError(502, 'auth_provider_error', 'Authentication service error');
  return (data?.factors ?? []) as Factor[];
}

const verifiedTotp = (fs: Factor[]) => fs.find((f) => f.factor_type === 'totp' && f.status === 'verified');

async function deleteFactors(userId: string, factors: Factor[]): Promise<void> {
  for (const f of factors) {
    const { error } = await serviceClient().auth.admin.mfa.deleteFactor({ id: f.id, userId });
    if (error) throw new AppError(502, 'auth_provider_error', 'Authentication service error');
  }
  forgetMfaState(userId);
}

/** Challenge + verify one code. Returns the new (aal2) session, or null when the code is wrong. */
async function verifyCode(token: string, factorId: string, code: string): Promise<SessionView | null> {
  const ch = await gotrue<{ id?: string; msg?: string; code?: string }>(`/factors/${factorId}/challenge`, token);
  if (ch.status === 429) throw tooMany('rate_limited', 'Too many attempts; try again later');
  if (ch.status >= 400 || !ch.data.id) {
    logger.warn({ status: ch.status, code: ch.data.code }, 'mfa challenge failed');
    throw new AppError(502, 'auth_provider_error', 'Authentication service error');
  }
  const v = await gotrue<SessionView & { code?: string; error_code?: string }>(`/factors/${factorId}/verify`, token, { challenge_id: ch.data.id, code });
  if (v.status === 429) throw tooMany('rate_limited', 'Too many attempts; try again later');
  if (v.status === 400 || v.status === 422) return null;
  if (v.status >= 400 || !v.data.access_token) {
    logger.warn({ status: v.status, code: v.data.error_code ?? v.data.code }, 'mfa verify failed');
    throw new AppError(502, 'auth_provider_error', 'Authentication service error');
  }
  const { access_token, refresh_token, expires_at, expires_in } = v.data;
  return { access_token, refresh_token, expires_at, expires_in };
}

/* ------------------------------------------------------------------ */
/* Lockout after repeated wrong codes                                  */
/* ------------------------------------------------------------------ */

async function assertNotLocked(userId: string): Promise<void> {
  const row = check(await serviceClient().from('mfa_attempts').select('locked_until').eq('user_id', userId).maybeSingle()) as { locked_until: string | null } | null;
  if (row?.locked_until && new Date(row.locked_until).getTime() > Date.now()) {
    throw new AppError(429, 'mfa_locked', `Too many wrong codes. Try again in ${LOCK_MINUTES} minutes.`, { locked_until: row.locked_until });
  }
}

async function recordFailure(userId: string): Promise<never> {
  const svc = serviceClient();
  const row = check(await svc.from('mfa_attempts').select('failures, locked_until').eq('user_id', userId).maybeSingle()) as { failures: number; locked_until: string | null } | null;
  // A lock that has run out starts a fresh count.
  const expired = row?.locked_until && new Date(row.locked_until).getTime() <= Date.now();
  const failures = (expired ? 0 : row?.failures ?? 0) + 1;
  const locked = failures >= MAX_FAILURES;
  const lockedUntil = locked ? new Date(Date.now() + LOCK_MINUTES * 60_000).toISOString() : null;
  check(await svc.from('mfa_attempts').upsert({ user_id: userId, failures: locked ? 0 : failures, locked_until: lockedUntil, updated_at: new Date().toISOString() }));
  if (locked) {
    await audit({ actorType: 'user', actorId: userId, action: 'account.mfa_locked', targetType: 'user', targetId: userId });
    throw new AppError(429, 'mfa_locked', `Too many wrong codes. Try again in ${LOCK_MINUTES} minutes.`, { locked_until: lockedUntil });
  }
  throw badRequest('mfa_code_invalid', 'That code didn\'t work. Check the time on your phone and try the newest code.', { attempts_left: MAX_FAILURES - failures });
}

async function clearFailures(userId: string): Promise<void> {
  await serviceClient().from('mfa_attempts').delete().eq('user_id', userId);
}

/**
 * Records an accepted authenticator code. Throws when it was already used in the
 * last few minutes, so a code someone saw over your shoulder (or a replayed
 * request) can't be used again. Runs after Supabase accepted the code, so only
 * real codes are stored; the unique key settles two requests racing.
 */
async function claimCode(userId: string, code: string): Promise<void> {
  const svc = serviceClient();
  const cutoff = new Date(Date.now() - USED_CODE_MINUTES * 60_000).toISOString();
  check(await svc.from('mfa_used_codes').delete().eq('user_id', userId).lt('used_at', cutoff));
  const { error } = await svc.from('mfa_used_codes').insert({ user_id: userId, code_hash: pepperedHash(`totp:${userId}:${code.trim()}`) });
  if (error?.code === '23505') throw badRequest('mfa_code_used', 'That code was already used. Wait for the next code in your app.');
  if (error) throw fromDbError(error);
}

/** Checks an authenticator code with lockout. Returns the new aal2 session. */
async function checkTotp(userId: string, token: string, code: string): Promise<SessionView> {
  await assertNotLocked(userId);
  const factor = verifiedTotp(await factorsOf(userId));
  if (!factor) throw conflict('mfa_not_enabled', 'Two-factor authentication is off for this account');
  const session = await verifyCode(token, factor.id, code);
  if (!session) return recordFailure(userId);
  await claimCode(userId, code);
  await clearFailures(userId);
  return session;
}

/** Uses up one backup code (with lockout). Throws when it is wrong or already used. */
async function consumeBackupCode(userId: string, code: string): Promise<void> {
  await assertNotLocked(userId);
  if (!looksLikeBackupCode(code)) return recordFailure(userId);
  const used = check(await serviceClient().from('mfa_backup_codes')
    .update({ used_at: new Date().toISOString() })
    .eq('user_id', userId).eq('code_hash', backupHash(userId, code)).is('used_at', null)
    .select('id')) as unknown[];
  if (used.length === 0) return recordFailure(userId);
  await clearFailures(userId);
}

/* ------------------------------------------------------------------ */
/* Security emails                                                     */
/* ------------------------------------------------------------------ */

type Notice = 'on' | 'off' | 'backup_used' | 'codes_new';

async function notify(userId: string, kind: Notice): Promise<void> {
  try {
    const { data } = await serviceClient().auth.admin.getUserById(userId);
    const to = data.user?.email;
    if (!to) return;
    const lang = await langOfUser(userId);
    const k = (s: string) => `mfa_${kind}_${s}` as MsgKey;
    const foot = t(lang, 'mfa_foot', { support: env().SUPPORT_EMAIL });
    await sendMail({
      to,
      subject: t(lang, k('subject')),
      text: `${t(lang, k('body'))}\n\n${foot}`,
      html: brandedHtml({ heading: t(lang, k('subject')), paragraphs: [t(lang, k('body'))], foot: [foot] }),
    });
  } catch (err) {
    // The change itself has happened; a missing email must not undo it.
    logger.warn({ err: (err as Error).message, kind }, 'mfa email not sent');
  }
}

/* ------------------------------------------------------------------ */
/* Public operations                                                   */
/* ------------------------------------------------------------------ */

export async function status(userId: string) {
  const factor = verifiedTotp(await factorsOf(userId));
  if (!factor) return { enabled: false, backup_codes_remaining: 0, enabled_at: null };
  const { count } = await serviceClient().from('mfa_backup_codes').select('id', { count: 'exact', head: true }).eq('user_id', userId).is('used_at', null);
  return { enabled: true, backup_codes_remaining: count ?? 0, enabled_at: factor.updated_at ?? factor.created_at ?? null };
}

/** Step 1 of setup: a new authenticator secret (QR code, otpauth link, key). */
export async function startEnroll(userId: string, token: string) {
  const factors = await factorsOf(userId);
  if (verifiedTotp(factors)) throw conflict('mfa_already_enabled', 'Two-factor authentication is already on');
  // Earlier unfinished setups would otherwise pile up (Supabase caps factors per user).
  await deleteFactors(userId, factors.filter((f) => f.status !== 'verified'));
  const res = await gotrue<{ id?: string; totp?: { qr_code: string; secret: string; uri: string }; msg?: string }>(
    '/factors', token, { factor_type: 'totp', friendly_name: `Authenticator ${Date.now()}`, issuer: 'Warrantra' });
  if (res.status === 429) throw tooMany();
  if (res.status >= 400 || !res.data.id || !res.data.totp) {
    logger.warn({ status: res.status, msg: res.data.msg }, 'mfa enroll failed');
    throw new AppError(502, 'auth_provider_error', 'Authentication service error');
  }
  return { factor_id: res.data.id, qr_code_svg: res.data.totp.qr_code, secret: res.data.totp.secret, uri: res.data.totp.uri };
}

/** Step 2 of setup: the first code turns 2FA on. Returns the aal2 session and the backup codes (shown once). */
export async function confirmEnroll(userId: string, token: string, factorId: string, code: string) {
  await assertNotLocked(userId);
  const factor = (await factorsOf(userId)).find((f) => f.id === factorId);
  if (!factor || factor.factor_type !== 'totp') throw badRequest('mfa_setup_expired', 'Setup expired. Start again.');
  if (factor.status === 'verified') throw conflict('mfa_already_enabled', 'Two-factor authentication is already on');
  const session = await verifyCode(token, factorId, code);
  if (!session) return recordFailure(userId);
  await claimCode(userId, code);
  await clearFailures(userId);
  forgetMfaState(userId);
  const backup_codes = await replaceBackupCodes(userId);
  await audit({ actorType: 'user', actorId: userId, action: 'account.mfa_enabled', targetType: 'user', targetId: userId });
  await notify(userId, 'on');
  return { enabled: true, session, backup_codes };
}

/** The code step after password / Google / email-link sign-in. */
export async function verifySignIn(userId: string, token: string, code: string) {
  const session = await checkTotp(userId, token, code);
  await audit({ actorType: 'user', actorId: userId, action: 'account.mfa_verified', targetType: 'user', targetId: userId });
  return { session };
}

/**
 * Lost phone: a backup code signs the person in and turns 2FA OFF (the current
 * session is aal1, which is fine once no factor is left). The app then offers to
 * set it up again on the new phone.
 */
export async function signInWithBackupCode(userId: string, code: string) {
  await consumeBackupCode(userId, code);
  await deleteFactors(userId, await factorsOf(userId));
  check(await serviceClient().from('mfa_backup_codes').delete().eq('user_id', userId));
  await audit({ actorType: 'user', actorId: userId, action: 'account.mfa_backup_code_used', targetType: 'user', targetId: userId, metadata: { mfa_disabled: true } });
  await notify(userId, 'backup_used');
  return { mfa_disabled: true };
}

/** New backup codes (the old ones stop working). Needs a current authenticator code. */
export async function regenerateBackupCodes(userId: string, token: string, code: string) {
  const session = await checkTotp(userId, token, code);
  const backup_codes = await replaceBackupCodes(userId);
  await audit({ actorType: 'user', actorId: userId, action: 'account.mfa_backup_codes_regenerated', targetType: 'user', targetId: userId });
  await notify(userId, 'codes_new');
  return { session, backup_codes };
}

/** Turns 2FA off with an authenticator code or a backup code. */
export async function disable(userId: string, token: string, input: { code?: string; backup_code?: string }) {
  let session: SessionView | null = null;
  if (input.code) session = await checkTotp(userId, token, input.code);
  else if (input.backup_code) await consumeBackupCode(userId, input.backup_code);
  else throw badRequest('code_required', 'Enter a code from your authenticator app or a backup code');
  await deleteFactors(userId, await factorsOf(userId));
  check(await serviceClient().from('mfa_backup_codes').delete().eq('user_id', userId));
  await audit({ actorType: 'user', actorId: userId, action: 'account.mfa_disabled', targetType: 'user', targetId: userId, metadata: { with: input.code ? 'totp' : 'backup_code' } });
  await notify(userId, 'off');
  return { enabled: false, session };
}

/** Whether a sign-in response's user already has 2FA on (the app then shows the code step). */
export const userHasVerifiedFactor = (user: { factors?: Array<{ status?: string }> | null } | null | undefined) =>
  (user?.factors ?? []).some((f) => f.status === 'verified');
