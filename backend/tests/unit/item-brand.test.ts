/**
 * Fixing an item's brand renames the manufacturer's warranty and registration
 * that were named after the old brand, and leaves a provider the person typed.
 */
import { describe, expect, it, vi } from 'vitest';

vi.mock('../../src/services/recall.service.js', () => ({ recallActions: vi.fn() }));
vi.mock('../../src/services/coverage.service.js', () => ({ coverage: {} }));

import { updateItem } from '../../src/services/item.service.js';
import type { Db } from '../../src/lib/supabase.js';

type Row = Record<string, unknown>;

/** Just enough of the query builder for these calls, over in-memory tables. */
function fakeDb(tables: Record<string, Row[]>) {
  const from = (table: string) => {
    const filters: Array<(r: Row) => boolean> = [];
    let patch: Row | null = null;
    let single = false;
    const run = () => {
      const rows = tables[table].filter((r) => filters.every((f) => f(r)));
      if (patch) rows.forEach((r) => Object.assign(r, patch));
      const out = rows.map((r) => ({ ...r }));
      return { data: single ? out[0] ?? null : out, error: null };
    };
    const q = {
      select: () => q,
      update: (p: Row) => ((patch = p), q),
      eq: (k: string, v: unknown) => (filters.push((r) => r[k] === v), q),
      in: (k: string, vs: unknown[]) => (filters.push((r) => vs.includes(r[k])), q),
      maybeSingle: () => ((single = true), q),
      then: (ok: (v: unknown) => unknown, bad?: (e: unknown) => unknown) => Promise.resolve(run()).then(ok, bad),
    };
    return q;
  };
  return { from } as unknown as Db;
}

const setup = () => ({
  items: [{ id: 'i1', brand: 'BOSCH', name: 'Drill', version: 1 }],
  warranties: [
    { id: 'w1', item_id: 'i1', coverage_type: 'manufacturer', provider_name: 'BOSCH' },
    { id: 'w2', item_id: 'i1', coverage_type: 'manufacturer', provider_name: 'Bosch Service Centre Berlin' },
    { id: 'w3', item_id: 'i1', coverage_type: 'retailer', provider_name: 'BOSCH' },
    { id: 'w4', item_id: 'i1', coverage_type: 'manufacturer', provider_name: null },
    { id: 'w5', item_id: 'other', coverage_type: 'manufacturer', provider_name: 'BOSCH' },
  ],
  registrations: [
    { id: 'r1', item_id: 'i1', provider_name: 'bosch' },
    { id: 'r2', item_id: 'i1', provider_name: 'MyBosch portal' },
  ],
});

const names = (rows: Row[]) => Object.fromEntries(rows.map((r) => [r.id, r.provider_name]));

describe('updateItem brand', () => {
  it('renames the manufacturer coverage that followed the old brand', async () => {
    const t = setup();
    await updateItem(fakeDb(t), 'i1', { brand: 'Makita' });
    expect(t.items[0].brand).toBe('Makita');
    expect(names(t.warranties)).toEqual({ w1: 'Makita', w2: 'Bosch Service Centre Berlin', w3: 'BOSCH', w4: 'Makita', w5: 'BOSCH' });
    expect(names(t.registrations)).toEqual({ r1: 'Makita', r2: 'MyBosch portal' });
  });

  it('leaves coverage alone when the brand is not changed or cleared', async () => {
    for (const patch of [{ name: 'Cordless drill' }, { brand: null }, { brand: '  ' }]) {
      const t = setup();
      await updateItem(fakeDb(t), 'i1', patch);
      expect(names(t.warranties)).toEqual(names(setup().warranties));
      expect(names(t.registrations)).toEqual(names(setup().registrations));
    }
  });
});
