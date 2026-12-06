/**
 * Live two-factor test against the configured Supabase project (migration 033
 * applied). Creates a throwaway user, walks setup, sign-in with a code, backup
 * codes, lockout and turning 2FA off, checks the database refuses aal1 sessions,
 * then deletes the user.
 *   npx tsx scripts/e2e-mfa.ts
 */
import 'dotenv/config';
import { createHmac, randomBytes } from 'node:crypto';
import request from 'supertest';
import { createClient } from '@supabase/supabase-js';
import { createApp } from '../src/app.js';

const svc = createClient(process.env.SUPABASE_URL!, process.env.SUPABASE_SERVICE_ROLE_KEY!, { auth: { persistSession: false } });
const app = createApp();
const results: boolean[] = [];
const check = (ok: boolean, name: string, detail?: unknown) => {
  results.push(ok);
  console.log(`${ok ? 'PASS' : 'FAIL'}  ${name}${!ok && detail !== undefined ? `  — ${JSON.stringify(detail).slice(0, 300)}` : ''}`);
};

function base32(s: string): Buffer {
  const A = 'ABCDEFGHIJKLMNOPQRSTUVWXYZ234567';
  let bits = '';
  for (const c of s.replace(/=+$/, '')) bits += A.indexOf(c).toString(2).padStart(5, '0');
  const out: number[] = [];
  for (let i = 0; i + 8 <= bits.length; i += 8) out.push(parseInt(bits.slice(i, i + 8), 2));
  return Buffer.from(out);
}
function totp(secret: string, at = Date.now()): string {
  const c = Buffer.alloc(8);
  c.writeBigUInt64BE(BigInt(Math.floor(at / 30_000)));
  const h = createHmac('sha1', base32(secret)).update(c).digest();
  const o = h[h.length - 1]! & 15;
  return String((h.readUInt32BE(o) & 0x7fffffff) % 1_000_000).padStart(6, '0');
}
const aalOf = (t: string) => JSON.parse(Buffer.from(t.split('.')[1]!, 'base64url').toString()).aal as string;
// Each code works once: wait for the next one when this one was already used.
const usedCodes = new Set<string>();
async function fresh(secret: string): Promise<string> {
  let c = totp(secret);
  while (usedCodes.has(`${secret}:${c}`)) {
    await new Promise((r) => setTimeout(r, 1000));
    c = totp(secret);
  }
  usedCodes.add(`${secret}:${c}`);
  return c;
}
const wrongCode = (secret: string) => String((Number(totp(secret)) + 500_000) % 1_000_000).padStart(6, '0');

const email = `e2e-mfa-${randomBytes(4).toString('hex')}@example.com`;
const password = `E2e-${randomBytes(12).toString('hex')}`;
const as = (token: string) => ({
  get: (p: string) => request(app).get(p).set('Authorization', `Bearer ${token}`),
  post: (p: string, body?: object) => request(app).post(p).set('Authorization', `Bearer ${token}`).send(body ?? {}),
});
const signIn = async () => (await request(app).post('/v1/auth/sign-in').send({ email, password })).body.data as { session: { access_token: string }; mfa_required: boolean };

let userId = '';
try {
  const u = await svc.auth.admin.createUser({ email, password, email_confirm: true });
  if (u.error) throw new Error(u.error.message);
  userId = u.data.user!.id;

  let s = await signIn();
  check(s.mfa_required === false, 'sign-in without 2FA needs no code');
  let A = as(s.session.access_token);
  check((await A.get('/v1/auth/mfa')).body.data?.enabled === false, '2FA starts off');

  // Setup
  const enroll = await A.post('/v1/auth/mfa/enroll');
  const e = enroll.body.data ?? {};
  check(enroll.status === 201 && String(e.qr_code_svg).includes('<svg') && /^otpauth:\/\/totp\/Warrantra:/.test(e.uri) && e.secret?.length >= 16, 'setup gives a QR code, an otpauth link and a key', enroll.body);
  const bad = await A.post('/v1/auth/mfa/enroll/verify', { factor_id: e.factor_id, code: wrongCode(e.secret) });
  check(bad.status === 400 && bad.body.error?.code === 'mfa_code_invalid', 'a wrong first code does not turn 2FA on', bad.body);
  const on = await A.post('/v1/auth/mfa/enroll/verify', { factor_id: e.factor_id, code: await fresh(e.secret) });
  const codes: string[] = on.body.data?.backup_codes ?? [];
  check(on.status === 200 && codes.length === 10 && aalOf(on.body.data.session.access_token) === 'aal2', 'the right code turns 2FA on, gives 10 backup codes and an aal2 session', on.body);
  const A2 = as(on.body.data.session.access_token);
  check((await A2.get('/v1/me')).status === 200, 'the aal2 session works');
  check((await A2.post('/v1/auth/mfa/enroll')).body.error?.code === 'mfa_already_enabled', 'setup cannot run twice');

  // Sign-in needs the code
  s = await signIn();
  check(s.mfa_required === true, 'sign-in now asks for the code');
  A = as(s.session.access_token);
  const blocked = await A.get('/v1/me');
  check(blocked.status === 403 && blocked.body.error?.code === 'mfa_required', 'an aal1 session gets 403 mfa_required from the API', blocked.status);
  check((await A.get('/v1/items')).status === 403, '... on every data route');
  const direct = createClient(process.env.SUPABASE_URL!, process.env.SUPABASE_ANON_KEY!, { auth: { persistSession: false }, global: { headers: { Authorization: `Bearer ${s.session.access_token}` } } });
  const pr = await direct.from('profiles').select('id');
  check(!!pr.error && /mfa_required/.test(pr.error.message), 'the database refuses an aal1 session straight away (PostgREST pre-request)', pr.error ?? pr.data);
  const st = await A.get('/v1/auth/mfa');
  check(st.body.data?.enabled === true && st.body.data?.backup_codes_remaining === 10, 'the code screen can read 2FA status');
  check((await A.post('/v1/auth/mfa/verify', { code: wrongCode(e.secret) })).body.error?.code === 'mfa_code_invalid', 'a wrong sign-in code is refused');
  const firstCode = await fresh(e.secret);
  const ok = await A.post('/v1/auth/mfa/verify', { code: firstCode });
  check(ok.status === 200 && aalOf(ok.body.data.session.access_token) === 'aal2', 'the right code gives an aal2 session', ok.body);
  const A3 = as(ok.body.data.session.access_token);
  check((await A3.get('/v1/me')).status === 200, '... which works');
  const direct2 = createClient(process.env.SUPABASE_URL!, process.env.SUPABASE_ANON_KEY!, { auth: { persistSession: false }, global: { headers: { Authorization: `Bearer ${ok.body.data.session.access_token}` } } });
  const pr2 = await direct2.from('profiles').select('id');
  check(!pr2.error && pr2.data?.length === 1, '... in the database too', pr2.error);

  // New backup codes
  check((await A3.post('/v1/auth/mfa/backup-codes', { code: wrongCode(e.secret) })).status === 400, 'new backup codes need a right code');
  const reused = await A3.post('/v1/auth/mfa/backup-codes', { code: firstCode });
  check(reused.status === 400 && reused.body.error?.code === 'mfa_code_used', 'a code that was already used is refused', reused.body);
  const regen = await A3.post('/v1/auth/mfa/backup-codes', { code: await fresh(e.secret) });
  const codes2: string[] = regen.body.data?.backup_codes ?? [];
  check(regen.status === 200 && codes2.length === 10 && codes2[0] !== codes[0], 'backup codes can be replaced', regen.body);

  // Lost phone: a backup code signs in and turns 2FA off
  s = await signIn();
  A = as(s.session.access_token);
  check((await A.post('/v1/auth/mfa/backup-code', { code: codes[0] })).body.error?.code === 'mfa_code_invalid', 'an old (replaced) backup code no longer works');
  const used = await A.post('/v1/auth/mfa/backup-code', { code: codes2[3]!.toLowerCase().replace('-', ' ') });
  check(used.status === 200 && used.body.data?.mfa_disabled === true, 'a backup code signs in and turns 2FA off', used.body);
  check((await A.get('/v1/me')).status === 200, 'the same session now works without a code');
  check((await A.get('/v1/auth/mfa')).body.data?.enabled === false, '2FA shows as off');
  check(!(await signIn()).mfa_required, 'the next sign-in asks for no code');

  // Turn off with a code
  s = await signIn();
  A = as(s.session.access_token);
  const e2 = (await A.post('/v1/auth/mfa/enroll')).body.data;
  const on2 = await A.post('/v1/auth/mfa/enroll/verify', { factor_id: e2.factor_id, code: await fresh(e2.secret) });
  const B = as(on2.body.data.session.access_token);
  const off = await B.post('/v1/auth/mfa/disable', { code: await fresh(e2.secret) });
  check(off.status === 200 && off.body.data?.enabled === false, 'an authenticator code turns 2FA off', off.body);

  // Lockout
  s = await signIn();
  A = as(s.session.access_token);
  const e3 = (await A.post('/v1/auth/mfa/enroll')).body.data;
  await A.post('/v1/auth/mfa/enroll/verify', { factor_id: e3.factor_id, code: await fresh(e3.secret) });
  s = await signIn();
  A = as(s.session.access_token);
  let last: request.Response | null = null;
  for (let i = 0; i < 5; i++) last = await A.post('/v1/auth/mfa/verify', { code: wrongCode(e3.secret) });
  check(last?.status === 429 && last.body.error?.code === 'mfa_locked', '5 wrong codes lock the code step', last?.body);
  const after = await A.post('/v1/auth/mfa/verify', { code: totp(e3.secret) });
  check(after.body.error?.code === 'mfa_locked', '... even for the right code, for 15 minutes', { status: after.status, body: after.body });
} catch (err) {
  check(false, 'script error', (err as Error).message);
} finally {
  if (userId) await svc.auth.admin.deleteUser(userId);
}

const failed = results.filter((r) => !r).length;
console.log(`\n${results.length - failed}/${results.length} passed`);
process.exit(failed ? 1 : 0);
