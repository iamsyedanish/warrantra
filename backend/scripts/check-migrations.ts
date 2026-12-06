/** Apply every migration + seed to an embedded Postgres and report the first failure. */
import { createDatabase, migrationFiles } from '../tests/sql/harness.js';

const files = migrationFiles();
const db = await createDatabase();
const tables = await db.query<{ n: number }>(`select count(*)::int as n from pg_tables where schemaname = 'public'`);
const noRls = await db.query<{ tablename: string }>(
  `select tablename from pg_tables where schemaname = 'public' and not rowsecurity order by 1`,
);
console.log(`Applied ${files.length} migrations; ${tables.rows[0]!.n} public tables.`);
if (noRls.rows.length) {
  console.error('Tables without RLS:', noRls.rows.map((r) => r.tablename).join(', '));
  process.exit(1);
}
console.log('RLS enabled on every public table.');
const noMfa = await db.query<{ tablename: string }>(
  `select t.tablename from pg_tables t where t.schemaname = 'public' and not exists (select 1 from pg_policies p where p.schemaname = 'public' and p.tablename = t.tablename and p.policyname = 'mfa_required') order by 1`,
);
if (noMfa.rows.length) {
  console.error('Tables without the mfa_required policy:', noMfa.rows.map((r) => r.tablename).join(', '));
  process.exit(1);
}
console.log('Two-factor policy on every public table.');
await db.close();
