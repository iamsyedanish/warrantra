import type { NextFunction, Request, Response } from 'express';
import { env } from '../config/env.js';
import { forbidden, unauthorized } from '../lib/errors.js';
import { serviceClient, userClient } from '../lib/supabase.js';
import { mfaEnabled } from '../services/mfa.service.js';

/**
 * Verifies the Supabase access token and binds a user-scoped client. Identity is
 * ONLY ever taken from the verified token — never from a request-body user_id.
 */
export async function requireAuth(req: Request, _res: Response, next: NextFunction): Promise<void> {
  try {
    const header = req.header('Authorization') ?? '';
    const match = /^Bearer\s+(.+)$/i.exec(header);
    if (!match) throw unauthorized();
    const token = match[1]!.trim();

    const { data, error } = await serviceClient().auth.getClaims(token);
    if (error || !data?.claims?.sub) throw unauthorized('invalid_token', 'Session expired or invalid');
    const claims = data.claims as unknown as Record<string, unknown>;
    if (claims.role !== 'authenticated') throw unauthorized('invalid_token');

    req.auth = { userId: String(claims.sub), token, claims, db: userClient(token) };
    next();
  } catch (err) {
    next(err);
  }
}

/** Optional auth: attaches context when a valid token is present. */
export async function optionalAuth(req: Request, res: Response, next: NextFunction): Promise<void> {
  if (!req.header('Authorization')) return next();
  return requireAuth(req, res, next);
}

/**
 * Sensitive operations (account deletion, identity linking, email change) require
 * a recent sign-in. The client re-authenticates and sends the fresh token.
 */
export function requireRecentAuth(req: Request, _res: Response, next: NextFunction): void {
  // `iat` is renewed on every token refresh, so it says nothing about when the
  // user last proved who they are. Supabase records the real sign-in time in
  // `amr[].timestamp` (kept across refreshes); use the most recent one.
  const amr = (req.auth?.claims as { amr?: Array<{ timestamp?: number }> } | undefined)?.amr;
  const signedInAt = Array.isArray(amr) ? Math.max(0, ...amr.map((m) => Number(m?.timestamp ?? 0))) : 0;
  const ageSeconds = Math.floor(Date.now() / 1000) - signedInAt;
  if (!signedInAt || ageSeconds > env().REAUTH_MAX_AGE_SECONDS) {
    return next(forbidden('reauthentication_required', 'Please sign in again to continue'));
  }
  next();
}

/**
 * Two-factor gate: once a person has 2FA on, a session that has not passed the
 * code step (aal1) reaches nothing past this point. App versions without the
 * code screen show the message, which tells people to update.
 */
export async function requireMfa(req: Request, _res: Response, next: NextFunction): Promise<void> {
  try {
    const auth = req.auth;
    if (!auth) throw unauthorized();
    if (auth.claims.aal !== 'aal2' && (await mfaEnabled(auth.userId))) {
      throw forbidden('mfa_required', 'Enter the code from your authenticator app to continue. If you don\'t see a code screen, update Warrantra to the latest version.');
    }
    next();
  } catch (err) {
    next(err);
  }
}

export function authOf(req: Request) {
  if (!req.auth) throw unauthorized();
  return req.auth;
}
