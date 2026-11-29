/**
 * Email forwarding through Resend receiving. Resend accepts mail for any
 * address on the receiving domain and sends a signed `email.received`
 * webhook with the email's id (no body or attachment bytes). We check the
 * signature, match the recipient to a forwarding address, record it and queue
 * an `email_ingest` job; the worker then downloads the attachments through
 * Resend's API and feeds them into the same draft pipeline as before.
 */
import { createHmac } from 'node:crypto';
import { env } from '../config/env.js';
import { AppError, check, unauthorized } from '../lib/errors.js';
import { pepperedHash, safeEqual } from '../lib/crypto.js';
import { logger } from '../lib/logger.js';
import { serviceClient } from '../lib/supabase.js';
import { enqueueJob } from './ops.service.js';

type Row = Record<string, unknown>;
const API = 'https://api.resend.com';

/** Forwarding addresses are 16-40 lowercase letters and digits (see inbound_addresses). */
const LOCAL_PART = /^[a-z0-9]{16,40}$/;
/** Never download more than this per file; the plan's own limit (10 MB) is checked after. */
const MAX_FILE_BYTES = 15 * 1024 * 1024;

export interface ResendReceivedEvent {
  type: string;
  data?: {
    email_id: string;
    from?: string;
    to?: string[];
    received_for?: string[];
    message_id?: string;
    subject?: string;
    attachments?: Array<{ id: string; filename?: string; content_type?: string }>;
  };
}

/**
 * Svix signature check used by Resend webhooks: HMAC-SHA256 of
 * `${svix-id}.${svix-timestamp}.${raw body}` with the base64 key after
 * `whsec_`, compared against each `v1,<base64>` in `svix-signature`.
 * Rejects timestamps more than 5 minutes away.
 */
export function verifyResendSignature(raw: string, headers: { id?: string; timestamp?: string; signature?: string }, now = Date.now()): void {
  const secret = env().RESEND_WEBHOOK_SECRET;
  if (!secret) throw unauthorized('inbound_not_configured');
  const { id, timestamp, signature } = headers;
  if (!id || !timestamp || !signature) throw unauthorized('invalid_webhook_signature');
  const ts = Number(timestamp);
  if (!Number.isFinite(ts) || Math.abs(now / 1000 - ts) > 300) throw unauthorized('webhook_timestamp_out_of_range');
  const key = Buffer.from(secret.replace(/^whsec_/, ''), 'base64');
  const expected = createHmac('sha256', key).update(`${id}.${timestamp}.${raw}`).digest('base64');
  const ok = signature.split(' ').some((part) => {
    const [version, sig] = part.split(',');
    return version === 'v1' && !!sig && safeEqual(sig, expected);
  });
  if (!ok) throw unauthorized('invalid_webhook_signature');
}

async function resendGet<T>(path: string): Promise<T> {
  const key = env().RESEND_API_KEY;
  if (!key) throw new AppError(503, 'mail_not_configured', 'Email receiving is not configured');
  const res = await fetch(`${API}${path}`, { headers: { Authorization: `Bearer ${key}` }, signal: AbortSignal.timeout(15_000) });
  if (!res.ok) throw new AppError(502, 'resend_fetch_failed', `Resend answered ${res.status}`);
  return (await res.json()) as T;
}

/** Record and queue a received email. Always quick, so Resend doesn't retry. */
export async function receiveResendInbound(event: ResendReceivedEvent) {
  if (event.type !== 'email.received' || !event.data?.email_id) return { ignored: true };
  const d = event.data;
  const domain = env().INBOUND_DOMAIN.toLowerCase();
  const local = [...(d.received_for ?? []), ...(d.to ?? [])]
    .map((r) => r.toLowerCase().match(/([a-z0-9._+-]+)@([a-z0-9.-]+)/))
    .find((m) => m && m[2] === domain && LOCAL_PART.test(m[1]!))?.[1];
  // Mail to other addresses (support@, hello@) belongs to the Resend inbox, not us.
  if (!local) return { ignored: true };

  const svc = serviceClient();
  const address = check(await svc.from('inbound_addresses').select('id, user_id, state').eq('local_part', local).maybeSingle()) as Row | null;

  // The full email carries the sender authentication results and sizes.
  const full = await resendGet<{ authentication?: { spf?: string; dkim?: string } | null; attachments?: Array<{ size?: number }> }>(
    `/emails/receiving/${encodeURIComponent(d.email_id)}`,
  ).catch((err: Error) => {
    logger.warn({ err: err.message }, 'resend email fetch failed');
    return null;
  });
  const auth = full?.authentication;
  const verdict = auth ? (auth.dkim === 'pass' || auth.spf === 'pass' ? 'pass' : 'fail') : 'none';

  const base = {
    provider: 'resend',
    provider_message_id: d.email_id,
    message_id_hash: d.message_id ? pepperedHash(d.message_id) : null,
    from_hash: d.from ? pepperedHash(d.from) : null,
    auth_verdict: verdict,
    attachment_count: d.attachments?.length ?? 0,
    total_bytes: (full?.attachments ?? []).reduce((a, x) => a + (x.size ?? 0), 0),
  };

  if (!address || address.state !== 'active') {
    await svc.from('inbound_emails').upsert({ ...base, state: 'unknown_address' }, { onConflict: 'provider,provider_message_id', ignoreDuplicates: true });
    return { accepted: false };
  }
  const { data, error } = await svc.from('inbound_emails')
    .insert({ ...base, inbound_address_id: address.id, user_id: address.user_id, state: 'received' }).select('id').single();
  if (error) {
    if (error.code === '23505') return { accepted: false, duplicate: true };
    throw new AppError(500, 'inbound_record_failed', 'Could not record inbound email');
  }
  await enqueueJob('email_ingest', { inbound_email_id: data.id, resend_email_id: d.email_id, title: draftTitle(d.subject, d.attachments?.[0]?.filename) },
    { userId: String(address.user_id), dedupeKey: `inbound:${data.id}`, priority: 30 });
  return { accepted: true };
}

/**
 * The worker's half: download a received email's attachments from Resend in
 * the shape the draft pipeline already reads. Download links last an hour.
 */
export async function fetchResendAttachments(emailId: string): Promise<{ files: Array<{ Name: string; Content: string; ContentType: string; ContentLength: number }>; tooLarge: number }> {
  const list = await resendGet<{ data: Array<{ filename?: string; content_type?: string; size?: number; download_url?: string }> }>(
    `/emails/receiving/${encodeURIComponent(emailId)}/attachments?limit=20`,
  );
  const out: Array<{ Name: string; Content: string; ContentType: string; ContentLength: number }> = [];
  let tooLarge = 0;
  for (const a of list.data ?? []) {
    if (!a.download_url) continue;
    // Big files are skipped without downloading them.
    if ((a.size ?? 0) > MAX_FILE_BYTES) {
      tooLarge++;
      continue;
    }
    if (!/^(image\/(jpeg|png|webp|heic|heif)|application\/pdf)$/i.test(a.content_type ?? '')) continue;
    const res = await fetch(a.download_url, { signal: AbortSignal.timeout(30_000) });
    if (!res.ok) continue;
    const bytes = Buffer.from(await res.arrayBuffer());
    if (bytes.length > MAX_FILE_BYTES) {
      tooLarge++;
      continue;
    }
    out.push({ Name: a.filename ?? 'receipt', Content: bytes.toString('base64'), ContentType: a.content_type ?? 'application/octet-stream', ContentLength: bytes.length });
  }
  return { files: out, tooLarge };
}

/**
 * A name for the draft so each forwarded email is recognisable: its subject
 * without "Fwd:", else the first file's name, else a plain label.
 */
export function draftTitle(subject?: string, filename?: string): string {
  const clean = (subject ?? '').replace(/^\s*((fwd?|fw|re)\s*:\s*)+/i, '').trim();
  if (clean) return clean.slice(0, 120);
  const file = (filename ?? '').replace(/\.[a-z0-9]{2,5}$/i, '').replace(/[_-]+/g, ' ').trim();
  return file ? file.slice(0, 120) : 'Forwarded receipt';
}
