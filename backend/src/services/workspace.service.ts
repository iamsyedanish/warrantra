/**
 * Household vault and business/property portfolio pilot (shared workspaces):
 * owner/admin/editor/viewer roles, invitations, revocation, item sharing,
 * locations, asset assignment, service history and maintenance.
 * Authorization is enforced by RLS + triggers; this layer adds invitations.
 */
import { logger } from '../lib/logger.js';
import { brandedHtml } from '../lib/email-html.js';
import { t } from '../lib/i18n.js';
import { langOfUser } from './locale.js';
import type { z } from 'zod';
import { env } from '../config/env.js';
import { check, forbidden, notFound } from '../lib/errors.js';
import { normalizeEmail, pepperedHash, randomToken } from '../lib/crypto.js';
import { serviceClient, type Db } from '../lib/supabase.js';
import { Locations, MaintenanceTasks, ServiceRecords, Workspaces, linkRows } from '../models/index.js';
import type {
  AssignBody, InviteBody, LocationBody, MaintenanceCompleteBody, MaintenanceTaskBody, MemberPatch, ServiceRecordBody, WorkspaceBody,
} from '../validators/index.js';
import { sendMail } from './mail.service.js';
import { audit, track } from './ops.service.js';
import { householdActivity } from './household-notify.service.js';

type Row = Record<string, unknown>;

export async function createWorkspace(db: Db, userId: string, body: z.infer<typeof WorkspaceBody>) {
  const ws = await Workspaces(db).insert({ ...body, owner_id: userId });
  await track(userId, 'household_created', {});
  await audit({ actorType: 'user', actorId: userId, action: 'workspace.created', targetType: 'workspace', targetId: String(ws.id), metadata: { kind: body.kind } });
  return ws;
}

export async function listWorkspaces(db: Db) {
  return check(await db.from('workspaces').select('*, workspace_members(user_id, role, state)').eq('archived', false));
}

export async function getWorkspace(db: Db, id: string) {
  const ws = await Workspaces(db).get(id, 'workspace_not_found');
  const [members, items, locations] = await Promise.all([
    db.from('workspace_members').select('user_id, role, state, joined_at, profiles(display_name)').eq('workspace_id', id),
    db.from('workspace_items').select('item_id, location_id, shared_by, shared_at, items(id, name, brand, model_number, lifecycle_state)').eq('workspace_id', id),
    db.from('locations').select('*').eq('workspace_id', id).eq('archived', false),
  ]);
  // Members can't read each other's profiles under RLS, so names came back
  // empty ("?"). The caller is a member (RLS returned this workspace), so show
  // each member's name, or their email when they haven't set one.
  const rows = check(members) as Row[];
  const ids = rows.map((m) => String(m.user_id));
  const profiles = ids.length
    ? ((check(await serviceClient().from('profiles').select('id, display_name, email').in('id', ids)) ?? []) as Row[])
    : [];
  const byId = new Map(profiles.map((p) => [String(p.id), p]));
  const named = rows.map((m) => {
    const p = byId.get(String(m.user_id));
    const name = (p?.display_name as string | null)?.trim() || (p?.email as string | null) || null;
    return { ...m, profiles: { display_name: name } };
  });
  return { ...ws, members: named, items: check(items), locations: check(locations) };
}

async function requireAdmin(db: Db, workspaceId: string, userId: string) {
  const m = check(await db.from('workspace_members').select('role, state').eq('workspace_id', workspaceId).eq('user_id', userId).maybeSingle()) as Row | null;
  if (!m || m.state !== 'active' || !['owner', 'admin'].includes(String(m.role))) throw forbidden('workspace_admin_required');
}

export async function invite(db: Db, userId: string, workspaceId: string, body: z.infer<typeof InviteBody>) {
  await requireAdmin(db, workspaceId, userId);
  const ws = await Workspaces(db).get(workspaceId, 'workspace_not_found');
  const token = randomToken(32);
  const inv = check(await serviceClient().from('workspace_invitations').insert({
    workspace_id: workspaceId, email_normalized: normalizeEmail(body.email), role: body.role, token_hash: pepperedHash(token), invited_by: userId,
  }).select('id, role, expires_at').single()) as Row;
  // Email is best effort: the inviter also gets the code back to share any way
  // they like (message, WhatsApp), so a mail failure doesn't lose the invite.
  let mailSent = true;
  try {
    // In the inviter's language: they likely share one with the person they invite.
    const lang = await langOfUser(userId);
    await sendMail({
      to: body.email,
      subject: t(lang, 'invite_subject', { household: String(ws.name) }),
      text: t(lang, 'invite_text', { household: String(ws.name), code: token }),
      html: brandedHtml({
        heading: t(lang, 'invite_heading', { household: String(ws.name) }),
        paragraphs: [t(lang, 'invite_intro'), t(lang, 'invite_steps')],
        code: token,
        foot: [t(lang, 'invite_foot')],
      }),
    });
  } catch (err) {
    mailSent = false;
    logger.warn({ err, workspaceId }, 'invite email failed; code returned to inviter');
  }
  await audit({ actorType: 'user', actorId: userId, action: 'workspace.invited', targetType: 'workspace', targetId: workspaceId, metadata: { role: body.role } });
  // The code is shown once to the inviter (an admin of this workspace) so they
  // can share it; only its hash is stored.
  return { ...inv, code: token, mail_sent: mailSent };
}

export async function acceptInvite(db: Db, userId: string, token: string) {
  const workspaceId = check(await db.rpc('accept_workspace_invitation', { p_token_hash: pepperedHash(token) })) as string;
  await audit({ actorType: 'user', actorId: userId, action: 'workspace.joined', targetType: 'workspace', targetId: workspaceId });
  householdActivity({ kind: 'joined', workspaceId, actorId: userId });
  return { workspace_id: workspaceId };
}

export async function revokeInvite(db: Db, userId: string, workspaceId: string, invitationId: string) {
  await requireAdmin(db, workspaceId, userId);
  check(await serviceClient().from('workspace_invitations').update({ revoked_at: new Date().toISOString() })
    .eq('id', invitationId).eq('workspace_id', workspaceId));
  return { revoked: true };
}

export async function updateMember(db: Db, userId: string, workspaceId: string, memberId: string, patch: z.infer<typeof MemberPatch>) {
  const res = check(await db.from('workspace_members').update(patch).eq('workspace_id', workspaceId).eq('user_id', memberId).select('*')) as Row[];
  if (res.length === 0) throw notFound('member_not_found');
  await audit({ actorType: 'user', actorId: userId, action: patch.state === 'revoked' ? 'workspace.member_revoked' : 'workspace.member_updated',
                targetType: 'workspace', targetId: workspaceId, metadata: { member: memberId, ...patch } });
  if (memberId !== userId) {
    householdActivity(patch.state === 'revoked'
      ? { kind: 'removed', workspaceId, actorId: userId, subjectId: memberId }
      : { kind: 'role_changed', workspaceId, actorId: userId, subjectId: memberId });
  }
  return { ...res[0], note: patch.state === 'revoked' ? 'Access was removed. Download links already issued expire within minutes.' : undefined };
}

export async function leave(db: Db, userId: string, workspaceId: string) {
  const res = check(await db.from('workspace_members').update({ state: 'left' }).eq('workspace_id', workspaceId).eq('user_id', userId).select('*')) as Row[];
  if (res.length === 0) throw notFound('member_not_found');
  householdActivity({ kind: 'left', workspaceId, actorId: userId });
  return { left: true };
}

export async function shareItem(db: Db, userId: string, workspaceId: string, itemId: string, locationId?: string | null) {
  await linkRows(db, 'workspace_items', [{ workspace_id: workspaceId, item_id: itemId, user_id: userId, shared_by: userId, location_id: locationId ?? null }]);
  if (locationId) await assign(db, userId, workspaceId, { item_id: itemId, location_id: locationId });
  householdActivity({ kind: 'shared', workspaceId, actorId: userId, itemId });
  return { shared: true };
}

export async function unshareItem(db: Db, workspaceId: string, itemId: string, userId?: string) {
  const res = check(await db.from('workspace_items').delete().eq('workspace_id', workspaceId).eq('item_id', itemId).select('item_id')) as Row[];
  if (res.length === 0) throw notFound('shared_item_not_found');
  if (userId) householdActivity({ kind: 'unshared', workspaceId, actorId: userId, itemId });
  return { unshared: true };
}

export const createLocation = async (db: Db, userId: string, workspaceId: string, body: z.infer<typeof LocationBody>) => {
  const row = await Locations(db).insert({ ...body, workspace_id: workspaceId, created_by: userId });
  await track(userId, 'portfolio_location_created', {});
  return row;
};
export async function updateLocation(db: Db, id: string, patch: Partial<z.infer<typeof LocationBody>> & { archived?: boolean }) {
  const row = await Locations(db).update(id, patch, undefined, 'location_not_found');
  // A removed location's items stay in the portfolio, just not filed anywhere.
  if (patch.archived) check(await db.from('workspace_items').update({ location_id: null }).eq('location_id', id));
  return row;
}

export async function assign(db: Db, userId: string, workspaceId: string, body: z.infer<typeof AssignBody>) {
  // Close the current assignment, then open a new one (full assignment history kept).
  check(await db.from('asset_assignments').update({ unassigned_at: new Date().toISOString() })
    .eq('workspace_id', workspaceId).eq('item_id', body.item_id).is('unassigned_at', null));
  const row = check(await db.from('asset_assignments').insert({
    workspace_id: workspaceId, item_id: body.item_id, location_id: body.location_id, assigned_by: userId, note: body.note ?? null,
  }).select('*').single());
  check(await db.from('workspace_items').update({ location_id: body.location_id }).eq('workspace_id', workspaceId).eq('item_id', body.item_id));
  return row;
}

export async function assetsByLocation(db: Db, workspaceId: string) {
  return check(await db.from('workspace_items')
    .select('location_id, locations(name, kind), items(id, name, brand, model_number, serial_number, lifecycle_state)')
    .eq('workspace_id', workspaceId));
}

// ---- service history -------------------------------------------------------
export async function addServiceRecord(db: Db, userId: string, body: z.infer<typeof ServiceRecordBody>) {
  const { attachment_ids, ...rest } = body;
  const row = await ServiceRecords(db).insert({ ...rest, created_by: userId });
  if (attachment_ids?.length) {
    await linkRows(db, 'service_record_attachments', attachment_ids.map((a) => ({ service_record_id: row.id, attachment_id: a, user_id: userId })));
  }
  return row;
}
export const listServiceRecords = async (db: Db, itemId: string) =>
  check(await db.from('service_records').select('*, service_record_attachments(attachment_id)').eq('item_id', itemId).order('service_date', { ascending: false }));
export const removeServiceRecord = (db: Db, id: string) => ServiceRecords(db).remove(id, 'service_record_not_found');

// ---- maintenance -----------------------------------------------------------
export const createTask = (db: Db, userId: string, body: z.infer<typeof MaintenanceTaskBody>) =>
  MaintenanceTasks(db).insert({ ...body, owner_id: userId });
export const updateTask = (db: Db, id: string, patch: Partial<z.infer<typeof MaintenanceTaskBody>>, version?: number) =>
  MaintenanceTasks(db).update(id, patch, version, 'task_not_found');
export const removeTask = (db: Db, id: string) => MaintenanceTasks(db).remove(id, 'task_not_found');
export const listTasks = async (db: Db, opts: { workspaceId?: string; itemId?: string }) => {
  let q = db.from('maintenance_tasks').select('*').neq('state', 'archived').order('next_due_on', { ascending: true, nullsFirst: false });
  if (opts.workspaceId) q = q.eq('workspace_id', opts.workspaceId);
  if (opts.itemId) q = q.eq('item_id', opts.itemId);
  return check(await q);
};
export async function completeTask(db: Db, id: string, body: z.infer<typeof MaintenanceCompleteBody>) {
  return check(await db.rpc('complete_maintenance_task', {
    p_task_id: id, p_service_date: body.service_date, p_notes: body.notes ?? null, p_provider: body.provider_name ?? null,
    p_cost: body.cost_amount ?? null, p_currency: body.cost_currency ?? null,
  }));
}
