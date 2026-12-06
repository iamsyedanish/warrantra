/**
 * Two-factor enforcement in the database: once someone has a verified
 * authenticator, a session that hasn't passed the code step (aal1) reaches
 * nothing, through tables, storage or PostgREST (pre-request check).
 */
import { describe, it, expect, beforeAll, afterAll } from 'vitest';
import type { PGlite } from '@electric-sql/pglite';
import { createDatabase, createUser, asUser, expectError } from './harness.js';

let db: PGlite;
let withMfa: string;
let without: string;

const ownProfile = (userId: string, aal: 'aal1' | 'aal2') =>
  asUser(db, userId, async (tx) => (await tx.query(`select id from public.profiles where id = $1`, [userId])).rows.length, { aal });

beforeAll(async () => {
  db = await createDatabase();
  withMfa = await createUser(db, 'mfa@example.com');
  without = await createUser(db, 'plain@example.com');
  await db.query(`insert into auth.mfa_factors (user_id, status) values ($1, 'verified')`, [withMfa]);
  await db.query(`insert into auth.mfa_factors (user_id, status) values ($1, 'unverified')`, [without]);
});

afterAll(async () => {
  await db?.close();
});

describe('two-factor enforcement', () => {
  it('people without a verified authenticator are not affected', async () => {
    expect(await ownProfile(without, 'aal1')).toBe(1);
    await asUser(db, without, (tx) => tx.query(`select app_private.check_request()`));
  });

  it('an aal1 session of someone with 2FA sees nothing', async () => {
    expect(await ownProfile(withMfa, 'aal1')).toBe(0);
  });

  it('an aal1 session of someone with 2FA cannot write', async () => {
    await expectError(
      asUser(db, withMfa, (tx) => tx.query(`update public.profiles set display_name = 'x' where id = $1 returning id`, [withMfa])
        .then((r) => { if (r.rows.length === 0) throw new Error('no rows changed'); })),
      /no rows changed|row-level security|mfa_required/,
    );
  });

  it('PostgREST requests (tables and RPCs) are refused before they run', async () => {
    await expectError(asUser(db, withMfa, (tx) => tx.query(`select app_private.check_request()`)), /mfa_required/);
  });

  it('after the code step (aal2) everything works again', async () => {
    expect(await ownProfile(withMfa, 'aal2')).toBe(1);
    await asUser(db, withMfa, (tx) => tx.query(`select app_private.check_request()`), { aal: 'aal2' });
  });

  it('backup codes, lockouts and used codes are never readable by the app', async () => {
    await expectError(asUser(db, withMfa, (tx) => tx.query(`select * from public.mfa_backup_codes`), { aal: 'aal2' }), /permission denied/);
    await expectError(asUser(db, withMfa, (tx) => tx.query(`select * from public.mfa_attempts`), { aal: 'aal2' }), /permission denied/);
    await expectError(asUser(db, withMfa, (tx) => tx.query(`select * from public.mfa_used_codes`), { aal: 'aal2' }), /permission denied/);
  });

  it('every public table carries the two-factor policy', async () => {
    const r = await db.query<{ tablename: string }>(`select t.tablename from pg_tables t where t.schemaname = 'public'
      and not exists (select 1 from pg_policies p where p.schemaname = 'public' and p.tablename = t.tablename and p.policyname = 'mfa_required')`);
    expect(r.rows.map((x) => x.tablename)).toEqual([]);
  });
});
