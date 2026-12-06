// Two-factor authentication: backup codes, lockout, and the API gate.
import './setup-env.js';
import type { NextFunction, Request, Response } from 'express';
import { afterEach, beforeEach, describe, expect, it, vi } from 'vitest';

type Row = Record<string, unknown>;
const tables: Record<string, Row[]> = { mfa_backup_codes: [], mfa_attempts: [], mfa_used_codes: [] };
let factors: Array<{ id: string; factor_type: string; status: string }> = [];
let rpcCalls = 0;

/** In-memory stand-in for the parts of the Supabase query builder mfa.service uses. */
function query(table: string) {
  const all = () => (tables[table] ??= []);
  let filters: Array<(r: Row) => boolean> = [];
  let op: { kind: 'select' | 'update' | 'delete'; value?: Row } = { kind: 'select' };
  let head = false;
  const rows = () => all().filter((r) => filters.every((f) => f(r)));
  const run = () => {
    const hit = rows();
    if (op.kind === 'update') for (const r of hit) Object.assign(r, op.value);
    if (op.kind === 'delete') tables[table] = all().filter((r) => !hit.includes(r));
    return { data: head ? null : hit, count: hit.length, error: null };
  };
  const q = {
    select: (_c?: string, o?: { head?: boolean }) => ((head = !!o?.head), q),
    update: (v: Row) => ((op = { kind: 'update', value: v }), q),
    delete: () => ((op = { kind: 'delete' }), q),
    insert: async (v: Row | Row[]) => {
      const rowsIn = Array.isArray(v) ? v : [v];
      if (table === 'mfa_used_codes') {
        if (rowsIn.some((r) => all().some((x) => x.user_id === r.user_id && x.code_hash === r.code_hash))) {
          return { data: null, error: { code: '23505', message: 'duplicate key' } };
        }
        all().push(...rowsIn.map((r) => ({ used_at: new Date().toISOString(), ...r })));
        return { data: null, error: null };
      }
      all().push(...rowsIn.map((r) => ({ used_at: null, ...r })));
      return { data: null, error: null };
    },
    upsert: async (v: Row) => {
      const i = all().findIndex((r) => r.user_id === v.user_id);
      if (i >= 0) all()[i] = { ...all()[i], ...v };
      else all().push(v);
      return { data: null, error: null };
    },
    eq: (k: string, v: unknown) => (filters.push((r) => r[k] === v), q),
    is: (k: string, v: unknown) => (filters.push((r) => (r[k] ?? null) === v), q),
    lt: (k: string, v: string) => (filters.push((r) => String(r[k]) < v), q),
    maybeSingle: async () => ({ data: rows()[0] ?? null, error: null }),
    then: (resolve: (v: unknown) => unknown) => Promise.resolve(resolve(run())),
  };
  return q;
}

vi.mock('../../src/lib/supabase.js', () => ({
  serviceClient: () => ({
    from: (t: string) => query(t),
    rpc: async () => (rpcCalls++, { data: factors.some((f) => f.status === 'verified'), error: null }),
    auth: {
      admin: {
        getUserById: async () => ({ data: { user: { email: 'a@example.com' } }, error: null }),
        mfa: {
          listFactors: async () => ({ data: { factors }, error: null }),
          deleteFactor: async ({ id }: { id: string }) => ((factors = factors.filter((f) => f.id !== id)), { data: null, error: null }),
        },
      },
    },
  }),
}));
const mails: string[] = [];
vi.mock('../../src/services/mail.service.js', () => ({ sendMail: async (m: { subject: string }) => void mails.push(m.subject) }));
vi.mock('../../src/services/ops.service.js', () => ({ audit: async () => undefined }));
vi.mock('../../src/services/locale.js', () => ({ langOfUser: async () => 'fr' }));

const mfa = await import('../../src/services/mfa.service.js');
const { requireMfa } = await import('../../src/middleware/auth.js');
const { pepperedHash } = await import('../../src/lib/crypto.js');

const USER = '11111111-1111-1111-1111-111111111111';

beforeEach(() => {
  tables.mfa_backup_codes = [];
  tables.mfa_attempts = [];
  tables.mfa_used_codes = [];
  factors = [{ id: 'f1', factor_type: 'totp', status: 'verified' }];
  mails.length = 0;
  rpcCalls = 0;
  mfa.forgetMfaState(USER);
});

function storeCode(code: string) {
  tables.mfa_backup_codes!.push({ user_id: USER, code_hash: pepperedHash(`mfa:${USER}:${mfa.normalizeBackupCode(code)}`), used_at: null });
}

describe('backup codes', () => {
  it('look like XXXXX-XXXXX and avoid look-alike characters', () => {
    const codes = Array.from({ length: 200 }, mfa.newBackupCode);
    for (const c of codes) expect(c).toMatch(/^[234679ACDEFGHJKMNPQRTUVWXYZ]{5}-[234679ACDEFGHJKMNPQRTUVWXYZ]{5}$/);
    expect(new Set(codes).size).toBe(codes.length);
  });

  it('accept lower case, spaces and a missing dash', () => {
    expect(mfa.normalizeBackupCode(' abcde fghjk ')).toBe('ABCDEFGHJK');
    expect(mfa.normalizeBackupCode('ABCDE-FGHJK')).toBe('ABCDEFGHJK');
  });

  it('sign in once, then 2FA is off and the other codes are gone', async () => {
    storeCode('AAAAA-BBBBB');
    storeCode('CCCCC-DDDDD');
    expect(await mfa.signInWithBackupCode(USER, 'aaaaabbbbb')).toEqual({ mfa_disabled: true });
    expect(factors).toHaveLength(0);
    expect(tables.mfa_backup_codes).toHaveLength(0);
    expect(mails).toEqual(['Un code de secours a servi à vous connecter']);
  });

  it('refuse a used or unknown code and count it as a failure', async () => {
    storeCode('AAAAA-BBBBB');
    tables.mfa_backup_codes![0]!.used_at = new Date().toISOString();
    await expect(mfa.signInWithBackupCode(USER, 'AAAAA-BBBBB')).rejects.toMatchObject({ code: 'mfa_code_invalid', details: { attempts_left: 4 } });
    expect(factors).toHaveLength(1);
  });
});

describe('lockout', () => {
  it('locks after 5 wrong codes, even for a right one', async () => {
    storeCode('AAAAA-BBBBB');
    for (let i = 0; i < 4; i++) await expect(mfa.signInWithBackupCode(USER, 'ZZZZZ-ZZZZZ')).rejects.toMatchObject({ code: 'mfa_code_invalid' });
    await expect(mfa.signInWithBackupCode(USER, 'ZZZZZ-ZZZZZ')).rejects.toMatchObject({ code: 'mfa_locked', status: 429 });
    await expect(mfa.signInWithBackupCode(USER, 'AAAAA-BBBBB')).rejects.toMatchObject({ code: 'mfa_locked' });
    expect(factors).toHaveLength(1);
  });

  it('starts counting again once the lock has run out', async () => {
    tables.mfa_attempts!.push({ user_id: USER, failures: 0, locked_until: new Date(Date.now() - 1000).toISOString() });
    storeCode('AAAAA-BBBBB');
    expect(await mfa.signInWithBackupCode(USER, 'AAAAA-BBBBB')).toEqual({ mfa_disabled: true });
    expect(tables.mfa_attempts).toHaveLength(0);
  });
});

describe('turning 2FA off', () => {
  it('with a backup code deletes the factor and sends the "off" email', async () => {
    storeCode('AAAAA-BBBBB');
    expect(await mfa.disable(USER, 'token', { backup_code: 'AAAAA-BBBBB' })).toEqual({ enabled: false, session: null });
    expect(factors).toHaveLength(0);
    expect(mails).toEqual(['La validation en deux étapes est désactivée']);
  });

  it('needs a code', async () => {
    await expect(mfa.disable(USER, 'token', {})).rejects.toMatchObject({ code: 'code_required' });
  });
});

describe('authenticator codes work once', () => {
  const session = { access_token: 'a', refresh_token: 'r' };
  beforeEach(() => {
    // Supabase accepts 123456 (challenge, then verify) every time it is asked.
    vi.stubGlobal('fetch', async (url: string) => new Response(JSON.stringify(String(url).endsWith('/challenge') ? { id: 'c1' } : session), { status: 200 }));
  });

  afterEach(() => vi.unstubAllGlobals());

  it('refuses the same code a second time, even though Supabase would accept it', async () => {
    expect(await mfa.verifySignIn(USER, 'token', '123456')).toEqual({ session });
    await expect(mfa.verifySignIn(USER, 'token', '123456')).rejects.toMatchObject({ code: 'mfa_code_used', status: 400 });
    await expect(mfa.disable(USER, 'token', { code: '123456' })).rejects.toMatchObject({ code: 'mfa_code_used' });
    expect(factors).toHaveLength(1);
  });

  it('a new code works, and an old code works again once its window is long gone', async () => {
    await mfa.verifySignIn(USER, 'token', '123456');
    expect(await mfa.verifySignIn(USER, 'token', '654321')).toEqual({ session });
    tables.mfa_used_codes![0]!.used_at = new Date(Date.now() - (mfa.USED_CODE_MINUTES * 60_000 + 1000)).toISOString();
    expect(await mfa.verifySignIn(USER, 'token', '123456')).toEqual({ session });
  });

  it('a reused code is not counted towards the lockout', async () => {
    await mfa.verifySignIn(USER, 'token', '123456');
    for (let i = 0; i < 6; i++) await expect(mfa.verifySignIn(USER, 'token', '123456')).rejects.toMatchObject({ code: 'mfa_code_used' });
    expect(tables.mfa_attempts).toHaveLength(0);
  });
});

describe('requireMfa', () => {
  async function run(aal: string) {
    let err: unknown = 'not-called';
    const next: NextFunction = (e?: unknown) => { err = e; };
    await requireMfa({ auth: { userId: USER, claims: { aal } } } as unknown as Request, {} as Response, next);
    return err as { code?: string; status?: number } | undefined;
  }

  it('lets an aal2 session through without a lookup', async () => {
    expect(await run('aal2')).toBeUndefined();
    expect(rpcCalls).toBe(0);
  });

  it('stops an aal1 session once 2FA is on', async () => {
    expect(await run('aal1')).toMatchObject({ code: 'mfa_required', status: 403 });
  });

  it('lets an aal1 session through when 2FA is off (and caches the answer briefly)', async () => {
    factors = [{ id: 'f1', factor_type: 'totp', status: 'unverified' }];
    expect(await run('aal1')).toBeUndefined();
    expect(await run('aal1')).toBeUndefined();
    expect(rpcCalls).toBe(1);
  });

  it('sign-in responses flag accounts that need the code step', () => {
    expect(mfa.userHasVerifiedFactor({ factors: [{ status: 'verified' }] })).toBe(true);
    expect(mfa.userHasVerifiedFactor({ factors: [{ status: 'unverified' }] })).toBe(false);
    expect(mfa.userHasVerifiedFactor({})).toBe(false);
  });
});
