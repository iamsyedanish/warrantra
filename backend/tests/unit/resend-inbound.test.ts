// Email forwarding through Resend: only correctly signed webhooks are taken,
// and only mail to a real forwarding address is queued.
import './setup-env.js';
import { createHmac } from 'node:crypto';
import { beforeEach, describe, expect, it, vi } from 'vitest';

type Row = Record<string, unknown>;
const inserted: Row[] = [];
const jobs: Row[] = [];
vi.mock('../../src/lib/supabase.js', () => ({
  serviceClient: () => ({
    from: (t: string) => {
      let rows: Row[] = t === 'inbound_addresses' ? [{ id: 'addr1', user_id: 'u1', state: 'active', local_part: 'abcdefgh12345678' }] : [];
      const q = {
        select: () => q,
        eq: (k: string, v: unknown) => ((rows = rows.filter((r) => r[k] === v)), q),
        maybeSingle: async () => ({ data: rows[0] ?? null, error: null }),
        insert: (r: Row) => (inserted.push({ table: t, ...r }), { select: () => ({ single: async () => ({ data: { id: 'in1' }, error: null }) }) }),
        upsert: async (r: Row) => (inserted.push({ table: t, ...r }), { error: null }),
      };
      return q;
    },
  }),
  BUCKETS: { files: 'files' },
}));
vi.mock('../../src/services/ops.service.js', () => ({ enqueueJob: async (_k: string, p: Row) => jobs.push(p) }));
vi.stubGlobal('fetch', async () => new Response(JSON.stringify({ authentication: { spf: 'pass', dkim: 'pass' }, attachments: [{ size: 1000 }] }), { status: 200 }));

const { verifyResendSignature, receiveResendInbound, draftTitle } = await import('../../src/services/resend-inbound.service.js');

const secret = process.env.RESEND_WEBHOOK_SECRET!;
function sign(body: string, id = 'msg_1', ts = Math.floor(Date.now() / 1000)) {
  const sig = createHmac('sha256', Buffer.from(secret.replace('whsec_', ''), 'base64')).update(`${id}.${ts}.${body}`).digest('base64');
  return { id, timestamp: String(ts), signature: `v1,${sig}` };
}

beforeEach(() => {
  inserted.length = 0;
  jobs.length = 0;
});

describe('Resend webhook signature', () => {
  const body = '{"type":"email.received"}';
  it('accepts a correct signature', () => {
    expect(() => verifyResendSignature(body, sign(body))).not.toThrow();
  });
  it('refuses a changed body, a wrong signature or an old timestamp', () => {
    expect(() => verifyResendSignature(body + ' ', sign(body))).toThrow();
    expect(() => verifyResendSignature(body, { ...sign(body), signature: 'v1,AAAA' })).toThrow();
    expect(() => verifyResendSignature(body, sign(body, 'msg_1', Math.floor(Date.now() / 1000) - 3600))).toThrow();
  });
});

describe('received email routing', () => {
  it('queues mail to a forwarding address, with sender checks', async () => {
    const r = await receiveResendInbound({ type: 'email.received', data: { email_id: 'em1', to: ['abcdefgh12345678@warrantra.com'], from: 'shop@store.com', message_id: '<m1>' } });
    expect(r).toEqual({ accepted: true });
    expect(jobs).toEqual([{ inbound_email_id: 'in1', resend_email_id: 'em1', title: 'Forwarded receipt' }]);
    expect(inserted[0]).toMatchObject({ provider: 'resend', auth_verdict: 'pass', user_id: 'u1', total_bytes: 1000 });
  });
  it('leaves support@ and other events alone', async () => {
    expect(await receiveResendInbound({ type: 'email.received', data: { email_id: 'em2', to: ['support@warrantra.com'] } })).toEqual({ ignored: true });
    expect(await receiveResendInbound({ type: 'email.sent' })).toEqual({ ignored: true });
    expect(jobs).toEqual([]);
  });
  it('records mail to an unknown forwarding address without queuing it', async () => {
    const r = await receiveResendInbound({ type: 'email.received', data: { email_id: 'em3', to: ['zzzzzzzzzzzzzzzz@warrantra.com'] } });
    expect(r).toEqual({ accepted: false });
    expect(jobs).toEqual([]);
  });
});

describe('draft names', () => {
  it('uses the subject without Fwd:, else the file name', () => {
    expect(draftTitle('Fwd: Your Currys receipt', 'a.pdf')).toBe('Your Currys receipt');
    expect(draftTitle('', 'mta-receipt.webp')).toBe('mta receipt');
    expect(draftTitle(undefined, undefined)).toBe('Forwarded receipt');
  });
});
