/**
 * Recall alerts in the database: everyone signed in reads the public recalls;
 * each person sees and decides only their own matches; the brand key on items
 * normalises the way the matcher does.
 */
import { describe, it, expect, beforeAll, afterAll } from 'vitest';
import type { PGlite } from '@electric-sql/pglite';
import { createDatabase, createUser, asUser, expectError } from './harness.js';

let db: PGlite;
let ana: string;
let ben: string;
let recallId: string;
let anaMatch: string;
let benMatch: string;

const newItem = async (userId: string, name: string, brand: string | null) =>
  (await db.query<{ id: string }>(`insert into public.items (user_id, name, brand) values ($1, $2, $3) returning id`, [userId, name, brand])).rows[0]!.id;

beforeAll(async () => {
  db = await createDatabase();
  ana = await createUser(db, 'ana@example.com');
  ben = await createUser(db, 'ben@example.com');
  recallId = (await db.query<{ id: string }>(
    `insert into public.product_recalls (source, source_ref, region, published_on, title, brand, brand_key, search_keys)
     values ('cpsc', '27065', 'US', '2026-11-20', 'Bose Recalls Battery Packs', 'Bose', 'bose', '{bose,battery}') returning id`)).rows[0]!.id;
  const a = await newItem(ana, 'Speaker', 'Bose');
  const b = await newItem(ben, 'Speaker', 'Bose');
  anaMatch = (await db.query<{ id: string }>(`insert into public.recall_matches (user_id, item_id, recall_id, strength) values ($1, $2, $3, 'model') returning id`, [ana, a, recallId])).rows[0]!.id;
  benMatch = (await db.query<{ id: string }>(`insert into public.recall_matches (user_id, item_id, recall_id, strength) values ($1, $2, $3, 'name') returning id`, [ben, b, recallId])).rows[0]!.id;
});

afterAll(async () => {
  await db?.close();
});

describe('recall alerts', () => {
  it('anyone signed in reads the public recalls, but cannot change them', async () => {
    const rows = await asUser(db, ana, async (tx) => (await tx.query(`select title from public.product_recalls`)).rows);
    expect(rows).toHaveLength(1);
    await expectError(asUser(db, ana, (tx) => tx.query(`update public.product_recalls set title = 'x'`)), /permission denied/);
    await expectError(asUser(db, ana, (tx) => tx.query(`insert into public.product_recalls (source, source_ref, region, published_on, title) values ('cpsc','1','US','2026-01-01','x')`)), /permission denied/);
  });

  it('people see only their own matches', async () => {
    const mine = await asUser(db, ana, async (tx) => (await tx.query<{ id: string }>(`select id from public.recall_matches`)).rows.map((r) => r.id));
    expect(mine).toEqual([anaMatch]);
  });

  it('people decide on their own match, not someone else’s, and only its state', async () => {
    const changed = await asUser(db, ana, async (tx) => (await tx.query(`update public.recall_matches set state = 'not_mine', decided_at = now() where id = $1 returning id`, [anaMatch])).rows.length);
    expect(changed).toBe(1);
    const other = await asUser(db, ana, async (tx) => (await tx.query(`update public.recall_matches set state = 'mine' where id = $1 returning id`, [benMatch])).rows.length);
    expect(other).toBe(0);
    await expectError(asUser(db, ana, (tx) => tx.query(`update public.recall_matches set strength = 'model' where id = $1`, [anaMatch])), /permission denied/);
  });

  it('sync progress is not readable by the app', async () => {
    await expectError(asUser(db, ana, (tx) => tx.query(`select * from public.recall_sync_state`)), /permission denied/);
  });

  it('item brand keys drop case, punctuation and company forms', async () => {
    const id = await newItem(ana, 'Drill', 'Black & Decker Inc.');
    const id2 = await newItem(ana, 'Dishwasher', 'Bosch GmbH');
    const id3 = await newItem(ana, 'Lamp', null);
    const rows = (await db.query<{ id: string; brand_key: string | null }>(`select id, brand_key from public.items where id = any($1)`, [[id, id2, id3]])).rows;
    const key = (x: string) => rows.find((r) => r.id === x)?.brand_key;
    expect(key(id)).toBe('blackdecker');
    expect(key(id2)).toBe('bosch');
    expect(key(id3)).toBeNull();
  });

  it('new accounts have recall alerts on', async () => {
    const prefs = (await db.query<{ p: Record<string, { enabled: boolean }> }>(`select notification_preferences as p from public.profiles where id = $1`, [ana])).rows[0]!.p;
    expect(prefs.recall?.enabled).toBe(true);
  });
});
