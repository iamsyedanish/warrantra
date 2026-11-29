// A resent offline change with the same Idempotency-Key is answered once.
import { describe, expect, it, vi } from 'vitest';

type Row = Record<string, unknown>;
const stored: Row[] = [];
vi.mock('../../src/lib/supabase.js', () => ({
  serviceClient: () => ({
    from: () => {
      let rows = stored;
      const q = {
        select: () => q,
        eq: (k: string, v: unknown) => ((rows = rows.filter((r) => r[k] === v)), q),
        maybeSingle: async () => ({ data: rows[0] ?? null, error: null }),
        insert: async (r: Row) => (stored.push(r), { error: null }),
      };
      return q;
    },
  }),
}));

const { replaySafe } = await import('../../src/middleware/replay-safe.js');

function call(key: string | undefined, path = '/payment-cards') {
  let created = 0;
  const out: { status?: number; body?: unknown; replay?: boolean; err?: unknown } = {};
  const req = { header: (h: string) => (h === 'Idempotency-Key' ? key : undefined), method: 'POST', baseUrl: '/v1', path, auth: { userId: 'u1' } } as never;
  const res = {
    statusCode: 200,
    status(n: number) { this.statusCode = n; out.status = n; return this; },
    setHeader: () => (out.replay = true),
    json(b: unknown) { out.body = b; out.status = this.statusCode; return this; },
  };
  const handler = () => { created++; res.status(201).json({ id: `card-${stored.length + created}` }); };
  return new Promise<typeof out & { created: () => number }>((resolve) => {
    void replaySafe()(req, res as never, (err?: unknown) => {
      if (err) out.err = err; else handler();
      setTimeout(() => resolve({ ...out, created: () => created }), 5);
    }).then(() => setTimeout(() => resolve({ ...out, created: () => created }), 5));
  });
}

describe('replay-safe adds', () => {
  it('saves once and answers a resend with the first result', async () => {
    const first = await call('key-abcdef12');
    const again = await call('key-abcdef12');
    expect(first.created()).toBe(1);
    expect(again.created()).toBe(0);
    expect(again.replay).toBe(true);
    expect(again.body).toEqual(first.body);
  });

  it('refuses a key reused for a different change', async () => {
    const other = await call('key-abcdef12', '/outcomes');
    expect((other.err as { code?: string }).code).toBe('idempotency_key_reused');
  });

  it('leaves requests without a key alone', async () => {
    const a = await call(undefined);
    expect(a.created()).toBe(1);
  });
});
