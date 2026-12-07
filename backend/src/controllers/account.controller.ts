/** Accounts, identity, profile, devices, entitlements, usage, consent, deletion. */
import type { Request, Response } from 'express';
import { langOf, t } from '../lib/i18n.js';
import { langOfUser } from '../services/locale.js';
import { authOf } from '../middleware/auth.js';
import { check } from '../lib/errors.js';
import { parseOrThrow } from '../lib/http.js';
import { serviceClient } from '../lib/supabase.js';
import { Profiles } from '../models/index.js';
import * as auth from '../services/auth.service.js';
import * as mfa from '../services/mfa.service.js';
import { providerName } from '../services/ai/provider.js';
import { pushProvider } from '../services/push/provider.js';
import * as billing from '../services/billing/billing.service.js';
import * as deletion from '../services/deletion.service.js';
import * as exporter from '../services/export.service.js';
import { inventoryReport } from '../services/inventory.service.js';
import { deviceView, entitlementView, list, one } from '../views/index.js';
import * as V from '../validators/index.js';
import { z } from 'zod';

export const AuthController = {
  signUp: async (req: Request, res: Response) => {
    res.status(201).json(one(await auth.signUp(parseOrThrow(V.SignUpBody, req.body, 'body'))));
  },
  signIn: async (req: Request, res: Response) => {
    const b = parseOrThrow(V.SignInBody, req.body, 'body');
    res.json(one(await auth.signInWithPassword(b.email, b.password)));
  },
  signInWithIdToken: async (req: Request, res: Response) => {
    res.json(one(await auth.signInWithIdToken(parseOrThrow(V.IdTokenBody, req.body, 'body'))));
  },
  refresh: async (req: Request, res: Response) => {
    res.json(one(await auth.refresh(parseOrThrow(V.RefreshBody, req.body, 'body').refresh_token)));
  },
  signOut: async (req: Request, res: Response) => {
    const scope = req.query.scope === 'global' ? 'global' : 'local';
    res.json(one(await auth.signOut(authOf(req).token, scope)));
  },
  verifyLink: async (req: Request, res: Response) => {
    const b = parseOrThrow(V.VerifyLinkBody, req.body, 'body');
    res.json(one(await auth.verifyEmailLink(b.token_hash, b.type)));
  },
  resendConfirmation: async (req: Request, res: Response) => {
    res.json(one(await auth.resendConfirmation(parseOrThrow(V.EmailBody, req.body, 'body').email)));
  },
  passwordReset: async (req: Request, res: Response) => {
    res.status(202).json(one(await auth.sendPasswordReset(parseOrThrow(V.EmailBody, req.body, 'body').email)));
  },
  updatePassword: async (req: Request, res: Response) => {
    res.json(one(await auth.updatePassword(authOf(req).userId, parseOrThrow(V.PasswordUpdateBody, req.body, 'body').password)));
  },
  identities: async (req: Request, res: Response) => {
    res.json(list(await auth.listIdentities(authOf(req).userId)));
  },
  linkIntent: async (req: Request, res: Response) => {
    const a = authOf(req);
    res.status(201).json(one(await auth.requestIdentityLink(a.db, a.userId, parseOrThrow(V.LinkIntentBody, req.body, 'body').provider)));
  },
};

export const MfaController = {
  status: async (req: Request, res: Response) => {
    res.json(one(await mfa.status(authOf(req).userId)));
  },
  enroll: async (req: Request, res: Response) => {
    const a = authOf(req);
    res.status(201).json(one(await mfa.startEnroll(a.userId, a.token)));
  },
  enrollVerify: async (req: Request, res: Response) => {
    const a = authOf(req);
    const b = parseOrThrow(V.MfaEnrollVerifyBody, req.body, 'body');
    res.json(one(await mfa.confirmEnroll(a.userId, a.token, b.factor_id, b.code)));
  },
  verify: async (req: Request, res: Response) => {
    const a = authOf(req);
    res.json(one(await mfa.verifySignIn(a.userId, a.token, parseOrThrow(V.MfaCodeBody, req.body, 'body').code)));
  },
  backupCode: async (req: Request, res: Response) => {
    res.json(one(await mfa.signInWithBackupCode(authOf(req).userId, parseOrThrow(V.MfaBackupCodeBody, req.body, 'body').code)));
  },
  regenerate: async (req: Request, res: Response) => {
    const a = authOf(req);
    res.json(one(await mfa.regenerateBackupCodes(a.userId, a.token, parseOrThrow(V.MfaCodeBody, req.body, 'body').code)));
  },
  disable: async (req: Request, res: Response) => {
    const a = authOf(req);
    res.json(one(await mfa.disable(a.userId, a.token, parseOrThrow(V.MfaDisableBody, req.body, 'body'))));
  },
};

export const MeController = {
  get: async (req: Request, res: Response) => {
    const a = authOf(req);
    const [profile, entitlement, usage] = await Promise.all([
      Profiles(a.db).get(a.userId),
      a.db.rpc('get_my_entitlement'),
      a.db.rpc('get_my_usage'),
    ]);
    // Travel/timezone: if the device reports a different zone than the profile, let the app ask
    // whether to switch (reminders reschedule automatically when the profile timezone changes).
    const devices = (check(await a.db.from('devices').select('timezone, last_seen_at').eq('token_state', 'active')
      .order('last_seen_at', { ascending: false }).limit(1)) ?? []) as Array<{ timezone: string | null }>;
    const deviceTz = devices[0]?.timezone ?? null;
    const timezoneHint = deviceTz && deviceTz !== profile.timezone
      ? { device_timezone: deviceTz, profile_timezone: profile.timezone,
          message: `Your phone is set to ${deviceTz}. Use it for reminder times?` }
      : null;
    res.json(one({ profile, entitlement: entitlementView(check(entitlement) as Record<string, unknown>), usage: check(usage),
                   timezone_hint: timezoneHint }));
  },
  update: async (req: Request, res: Response) => {
    const a = authOf(req);
    const patch = parseOrThrow(V.ProfilePatch, req.body, 'body');
    if (patch.notification_preferences) {
      // Merge with existing preferences so partial updates do not erase other blocks.
      const current = (await Profiles(a.db).get(a.userId)).notification_preferences as Record<string, unknown>;
      patch.notification_preferences = { ...current, ...patch.notification_preferences } as typeof patch.notification_preferences;
    }
    const row = await Profiles(a.db).update(a.userId, patch);
    // Supabase's own emails (reset, email change) read the language from the user's metadata.
    if (patch.locale) await auth.setAuthLocale(a.userId, patch.locale);
    res.json(one(row));
  },
  aiConsent: async (req: Request, res: Response) => {
    const b = parseOrThrow(V.AiConsentBody, req.body, 'body');
    res.json(one({
      ...(await auth.recordAiConsent(authOf(req).userId, b.granted, b.consent_version)),
      disclosure: `When you use AI extraction, the selected receipt image/PDF or text is sent to our AI provider (${providerName()}) to read it. ` +
        'It is not used to make decisions about you, and the provider is asked not to store it. Manual entry never shares data with an AI provider.',
    }));
  },
  entitlement: async (req: Request, res: Response) => {
    res.json(one(entitlementView(check(await authOf(req).db.rpc('get_my_entitlement')) as Record<string, unknown>)));
  },
  usage: async (req: Request, res: Response) => {
    res.json(one(check(await authOf(req).db.rpc('get_my_usage'))));
  },
  /** Paywall offer for the running price experiment (sticky per user). */
  offer: async (req: Request, res: Response) => {
    res.json(one(check(await authOf(req).db.rpc('get_price_offer'))));
  },
  /** Home inventory report (Pro): a PDF of everything owned, for an insurer. */
  inventoryReport: async (req: Request, res: Response) => {
    const body = parseOrThrow(z.strictObject({ include_receipts: z.boolean().default(true), include_photos: z.boolean().default(true) }), req.body ?? {}, 'body');
    const a = authOf(req);
    res.json(one(await inventoryReport(a.db, a.userId, { receipts: body.include_receipts, photos: body.include_photos })));
  },
  annualSummary: async (req: Request, res: Response) => {
    const year = Number(req.query.year ?? new Date().getUTCFullYear());
    if (!Number.isInteger(year) || year < 2000 || year > 2100) {
      res.status(400).json({ error: { code: 'invalid_year', message: 'Use a four-digit year', request_id: req.id } });
      return;
    }
    res.json(one(check(await authOf(req).db.rpc('get_annual_summary', { p_year: year }))));
  },
  restorePurchases: async (req: Request, res: Response) => {
    const a = authOf(req);
    await billing.restore(a.userId);
    res.json(one(entitlementView(check(await a.db.rpc('get_my_entitlement')) as Record<string, unknown>)));
  },
  verifyPlayPurchase: async (req: Request, res: Response) => {
    const a = authOf(req);
    const b = parseOrThrow(V.PlayPurchaseBody, req.body, 'body');
    await billing.verifyPlayPurchase(a.userId, b.purchase_token);
    res.json(one(entitlementView(check(await a.db.rpc('get_my_entitlement')) as Record<string, unknown>)));
  },
  /** Sends a sample reminder to this account's phones so the user can check delivery. */
  testPush: async (req: Request, res: Response) => {
    const a = authOf(req);
    const devices = (check(await serviceClient().from('devices').select('id, push_token')
      .eq('user_id', a.userId).eq('token_state', 'active').in('permission_state', ['granted', 'provisional'])
      .not('push_token', 'is', null)) ?? []) as Array<{ id: string; push_token: string }>;
    let sent = 0;
    const lang = await langOfUser(a.userId);
    for (const d of devices) {
      const r = await pushProvider().send({
        token: d.push_token,
        title: t(lang, 'test_push_title'),
        body: t(lang, 'test_push_body'),
        data: { type: 'test' },
      });
      if (r.status === 'accepted') sent++;
      if (r.status === 'invalid_token') await serviceClient().from('devices').update({ token_state: 'stale' }).eq('id', d.id);
    }
    res.json(one({ devices: devices.length, sent }));
  },
  registerDevice: async (req: Request, res: Response) => {
    const b = parseOrThrow(V.DeviceBody, req.body, 'body');
    const row = check(await authOf(req).db.rpc('register_device', {
      p_installation_id: b.installation_id, p_platform: b.platform, p_push_token: b.push_token ?? null,
      p_permission_state: b.permission_state, p_app_version: b.app_version ?? null, p_locale: b.locale ?? null, p_timezone: b.timezone ?? null,
    })) as Record<string, unknown>;
    res.json(one(deviceView(row)));
  },
  listDevices: async (req: Request, res: Response) => {
    res.json(list(check(await authOf(req).db.from('devices').select('id, installation_id, platform, permission_state, token_state, app_version, last_seen_at'))));
  },
  removeDevice: async (req: Request, res: Response) => {
    check(await authOf(req).db.from('devices').delete().eq('id', String(req.params.id)));
    res.status(204).end();
  },
  // --- export (never paywalled) ---
  requestExport: async (req: Request, res: Response) => {
    const a = authOf(req);
    const includeFiles = req.body?.include_files !== false;
    const workspaceId = typeof req.body?.workspace_id === 'string' ? req.body.workspace_id : undefined;
    res.status(202).json(one(await exporter.requestExport(a.db, a.userId, { includeFiles, workspaceId })));
  },
  listExports: async (req: Request, res: Response) => {
    res.json(list(check(await authOf(req).db.from('export_jobs').select('id, scope, state, item_count, file_count, requested_at, completed_at, expires_at')
      .order('requested_at', { ascending: false }).limit(20))));
  },
  exportLinks: async (req: Request, res: Response) => {
    res.json(one(await exporter.exportLinks(authOf(req).db, String(req.params.id))));
  },
  // --- deletion ---
  requestDeletion: async (req: Request, res: Response) => {
    res.status(202).json(one(await deletion.requestDeletion(authOf(req).userId, 'in_app')));
  },
  confirmDeletion: async (req: Request, res: Response) => {
    parseOrThrow(V.DeletionConfirmBody, req.body, 'body');
    res.status(202).json(one(await deletion.confirmDeletion(authOf(req).userId)));
  },
  cancelDeletion: async (req: Request, res: Response) => {
    res.json(one(await deletion.cancelDeletion(authOf(req).userId)));
  },
  deletionStatus: async (req: Request, res: Response) => {
    res.json(list(check(await authOf(req).db.from('deletion_requests').select('id, source, state, created_at, completed_at').order('created_at', { ascending: false }).limit(5))));
  },
};

export const PublicController = {
  webDeletionStart: async (req: Request, res: Response) => {
    res.status(202).json(one(await deletion.startWebDeletion(parseOrThrow(V.EmailBody, req.body, 'body').email, langOf(req.headers['accept-language']))));
  },
  webDeletionVerify: async (req: Request, res: Response) => {
    res.json(one(await deletion.verifyWebDeletion(parseOrThrow(V.WebDeletionVerifyBody, req.body, 'body').token)));
  },
  retention: async (_req: Request, res: Response) => {
    res.json(list(check(await serviceClient().from('retention_policies').select('data_class, retention_days, description, published_at').order('data_class'))));
  },
  plans: async (_req: Request, res: Response) => {
    const rows = check(await serviceClient().from('plan_limits').select('plan_code, version, max_items, storage_bytes, ai_actions_per_month, ai_lifetime_trial_actions, max_file_bytes, max_pdf_pages_stored, max_ai_pages_per_action, claim_pack_level, ai_claim_draft, workspaces_enabled, max_workspace_members, email_forwarding_enabled')
      .is('effective_to', null).in('plan_code', ['free', 'pro']).order('plan_code'));
    res.json(list(rows as unknown[], undefined, { note: 'Allowances are proposed operating controls. Failed AI actions do not use allowance; archived items still count.' }));
  },
};
