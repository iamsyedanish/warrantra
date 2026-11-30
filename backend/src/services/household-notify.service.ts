/**
 * Household activity notifications: when someone joins, leaves or is removed,
 * shares or stops sharing an item, or changes a shared item, the other active
 * members get a push. Never the person who did it, never anyone who turned
 * household alerts off, and never a household they are no longer in.
 *
 * Best effort and off the request path: callers fire and forget, and a push
 * failure never fails the change itself.
 */
import { check } from '../lib/errors.js';
import { t, type Lang } from '../lib/i18n.js';
import { langsOf } from './locale.js';
import { logger } from '../lib/logger.js';
import { serviceClient } from '../lib/supabase.js';
import { pushProvider } from './push/provider.js';

type Row = Record<string, unknown>;

export type HouseholdEvent =
  | { kind: 'joined' | 'left'; workspaceId: string; actorId: string }
  | { kind: 'removed' | 'role_changed'; workspaceId: string; actorId: string; subjectId: string }
  | { kind: 'shared' | 'unshared'; workspaceId: string; actorId: string; itemId: string }
  | { kind: 'item_updated' | 'coverage_updated'; actorId: string; itemId: string };

/** Repeated edits to one shared item by one person become a single alert. */
const THROTTLE_MS = 10 * 60_000;
const recent = new Map<string, number>();

function throttled(key: string): boolean {
  const now = Date.now();
  for (const [k, t] of recent) if (now - t > THROTTLE_MS) recent.delete(k);
  if (recent.has(key)) return true;
  recent.set(key, now);
  return false;
}

/** Only for tests. */
export function resetHouseholdThrottle(): void {
  recent.clear();
}

async function nameOf(userId: string): Promise<string> {
  const p = check(await serviceClient().from('profiles').select('display_name, email').eq('id', userId).maybeSingle()) as Row | null;
  const name = (p?.display_name as string | null)?.trim();
  if (name) return name;
  const email = (p?.email as string | null) ?? '';
  return email.split('@')[0] || t('en', 'hh_someone');
}

async function itemName(itemId: string): Promise<string> {
  const i = check(await serviceClient().from('items').select('name').eq('id', itemId).maybeSingle()) as Row | null;
  return (i?.name as string | null) ?? 'an item';
}

async function activeMembers(workspaceId: string): Promise<string[]> {
  const rows = check(await serviceClient().from('workspace_members').select('user_id').eq('workspace_id', workspaceId).eq('state', 'active')) as Row[];
  return rows.map((r) => String(r.user_id));
}

/** Members who left alerts on (the default). */
async function wantAlerts(userIds: string[]): Promise<string[]> {
  if (userIds.length === 0) return [];
  const rows = check(await serviceClient().from('profiles').select('id, notification_preferences').in('id', userIds)) as Row[];
  const off = new Set(
    rows.filter((r) => ((r.notification_preferences as Row | null)?.household as Row | undefined)?.enabled === false).map((r) => String(r.id)),
  );
  return userIds.filter((u) => !off.has(u));
}

/** The body is worded per recipient, in each person's app language. */
async function pushTo(userIds: string[], title: string, body: (lang: Lang) => string, data: Record<string, string>): Promise<number> {
  const svc = serviceClient();
  const recipients = await wantAlerts(userIds);
  if (recipients.length === 0) return 0;
  const langs = await langsOf(recipients);
  const devices = check(await svc.from('devices').select('id, user_id, push_token, permission_state').in('user_id', recipients).eq('token_state', 'active')) as Row[];
  const provider = pushProvider();
  let sent = 0;
  for (const d of devices) {
    if (!d.push_token || !(d.permission_state === 'granted' || d.permission_state === 'provisional')) continue;
    const lang = langs.get(String(d.user_id)) ?? 'en';
    const r = await provider.send({ token: String(d.push_token), title, body: body(lang), data, channel: 'household' });
    if (r.status === 'accepted') sent++;
    else if (r.status === 'invalid_token') await svc.from('devices').update({ token_state: 'stale' }).eq('id', d.id as string);
  }
  return sent;
}

async function workspaceName(workspaceId: string): Promise<string> {
  const w = check(await serviceClient().from('workspaces').select('name').eq('id', workspaceId).maybeSingle()) as Row | null;
  return (w?.name as string | null) ?? 'Your household';
}

/** Sends the alerts for one event. Returns how many pushes were accepted. */
export async function notifyHousehold(e: HouseholdEvent): Promise<number> {
  const actor = await nameOf(e.actorId);
  let sent = 0;

  if (e.kind === 'item_updated' || e.kind === 'coverage_updated') {
    // Only items shared into a household; a private item stays quiet.
    const links = check(await serviceClient().from('workspace_items').select('workspace_id').eq('item_id', e.itemId)) as Row[];
    if (links.length === 0 || throttled(`${e.kind}:${e.actorId}:${e.itemId}`)) return 0;
    const item = await itemName(e.itemId);
    for (const l of links) {
      const wsId = String(l.workspace_id);
      const others = (await activeMembers(wsId)).filter((u) => u !== e.actorId);
      const body = (l: Lang) => t(l, e.kind === 'item_updated' ? 'hh_item_updated' : 'hh_coverage_updated', { actor, item });
      sent += await pushTo(others, await workspaceName(wsId), body, { type: 'household', workspace_id: wsId, item_id: e.itemId });
    }
    return sent;
  }

  return notifyMembers(e as Extract<HouseholdEvent, { workspaceId: string }>, actor);
}

async function notifyMembers(e: Extract<HouseholdEvent, { workspaceId: string }>, actor: string): Promise<number> {
  let sent = 0;
  const household = await workspaceName(e.workspaceId);
  const members = await activeMembers(e.workspaceId);
  const others = members.filter((u) => u !== e.actorId);
  const data: Record<string, string> = { type: 'household', workspace_id: e.workspaceId };

  switch (e.kind) {
    case 'joined':
      return pushTo(others, household, (l) => t(l, 'hh_joined', { actor, household }), data);
    case 'left':
      return pushTo(others, household, (l) => t(l, 'hh_left', { actor, household }), data);
    case 'removed': {
      const subject = await nameOf(e.subjectId);
      sent += await pushTo([e.subjectId], household, (l) => t(l, 'hh_removed_you', { actor, household }), { type: 'household_removed' });
      sent += await pushTo(others.filter((u) => u !== e.subjectId), household, (l) => t(l, 'hh_removed_other', { actor, subject, household }), data);
      return sent;
    }
    case 'role_changed':
      return pushTo([e.subjectId], household, (l) => t(l, 'hh_role_changed', { actor, household }), data);
    case 'shared':
    case 'unshared': {
      const item = await itemName(e.itemId);
      const body = (l: Lang) => t(l, e.kind === 'shared' ? 'hh_shared' : 'hh_unshared', { actor, item, household });
      return pushTo(others, household, body, { ...data, ...(e.kind === 'shared' ? { item_id: e.itemId } : {}) });
    }
  }
}

/** Fire and forget from a request: logs failures, never throws. */
export function householdActivity(e: HouseholdEvent): void {
  notifyHousehold(e).catch((err: Error) => logger.warn({ err: err.message, kind: e.kind }, 'household notification failed'));
}
