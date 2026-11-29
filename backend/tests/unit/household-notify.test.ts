// Household activity alerts: who gets told, and with what words.
import { beforeEach, describe, expect, it, vi } from 'vitest';

type Row = Record<string, unknown>;
const tables: Record<string, Row[]> = {};

/** A tiny in-memory stand-in for the Supabase query builder (select/eq/in/maybeSingle/update). */
function query(table: string) {
  let rows = [...(tables[table] ?? [])];
  let updating: Row | null = null;
  const q = {
    select: () => q,
    update: (v: Row) => ((updating = v), q),
    eq: (k: string, v: unknown) => ((rows = rows.filter((r) => r[k] === v)), q),
    in: (k: string, vs: unknown[]) => ((rows = rows.filter((r) => vs.includes(r[k]))), q),
    maybeSingle: async () => ({ data: rows[0] ?? null, error: null }),
    then: (resolve: (v: { data: Row[]; error: null }) => unknown) => {
      if (updating) for (const r of rows) Object.assign(r, updating);
      return Promise.resolve(resolve({ data: rows, error: null }));
    },
  };
  return q;
}

vi.mock('../../src/lib/supabase.js', () => ({ serviceClient: () => ({ from: (t: string) => query(t) }) }));

const sent: { token: string; body: string; channel?: string }[] = [];
const { setPushProviderForTests } = await import('../../src/services/push/provider.js');
const { notifyHousehold, resetHouseholdThrottle } = await import('../../src/services/household-notify.service.js');

beforeEach(() => {
  sent.length = 0;
  resetHouseholdThrottle();
  setPushProviderForTests({ name: 'test', send: async (m) => (sent.push({ token: m.token, body: m.body, channel: m.channel }), { status: 'accepted', providerMessageId: null }) });
  Object.assign(tables, {
    profiles: [
      { id: 'ana', display_name: 'Ana', email: 'ana@x.com', notification_preferences: {} },
      { id: 'ben', display_name: null, email: 'ben@x.com', notification_preferences: {} },
      { id: 'cy', display_name: 'Cy', email: 'cy@x.com', notification_preferences: { household: { enabled: false } } },
    ],
    workspaces: [{ id: 'w1', name: 'Rivera home' }],
    workspace_members: [
      { workspace_id: 'w1', user_id: 'ana', state: 'active' },
      { workspace_id: 'w1', user_id: 'ben', state: 'active' },
      { workspace_id: 'w1', user_id: 'cy', state: 'active' },
      { workspace_id: 'w1', user_id: 'dee', state: 'left' },
    ],
    devices: [
      { id: 'd-ana', user_id: 'ana', push_token: 'tok-ana', permission_state: 'granted', token_state: 'active' },
      { id: 'd-ben', user_id: 'ben', push_token: 'tok-ben', permission_state: 'granted', token_state: 'active' },
      { id: 'd-cy', user_id: 'cy', push_token: 'tok-cy', permission_state: 'granted', token_state: 'active' },
      { id: 'd-dee', user_id: 'dee', push_token: 'tok-dee', permission_state: 'granted', token_state: 'active' },
    ],
    items: [{ id: 'i1', name: 'Washer' }, { id: 'i2', name: 'Private lamp' }],
    workspace_items: [{ workspace_id: 'w1', item_id: 'i1' }],
  });
});

describe('household alerts', () => {
  it('tells the other active members, not the person who did it, not those who opted out or left', async () => {
    await notifyHousehold({ kind: 'joined', workspaceId: 'w1', actorId: 'ana' });
    expect(sent).toEqual([{ token: 'tok-ben', body: 'Ana joined Rivera home.', channel: 'household' }]);
  });

  it('uses the email name when there is no display name', async () => {
    await notifyHousehold({ kind: 'shared', workspaceId: 'w1', actorId: 'ben', itemId: 'i1' });
    expect(sent.map((s) => s.body)).toEqual(['ben shared Washer with Rivera home.']);
  });

  it('a removed member is told directly, the rest hear who was removed', async () => {
    await notifyHousehold({ kind: 'removed', workspaceId: 'w1', actorId: 'ana', subjectId: 'ben' });
    expect(sent).toContainEqual({ token: 'tok-ben', body: 'Ana removed you from Rivera home.', channel: 'household' });
    expect(sent.some((s) => s.token === 'tok-ana')).toBe(false);
  });

  it('edits to a shared item alert once per 10 minutes; private items stay quiet', async () => {
    await notifyHousehold({ kind: 'item_updated', actorId: 'ana', itemId: 'i1' });
    await notifyHousehold({ kind: 'item_updated', actorId: 'ana', itemId: 'i1' });
    await notifyHousehold({ kind: 'item_updated', actorId: 'ana', itemId: 'i2' });
    expect(sent.map((s) => s.body)).toEqual(['Ana updated Washer.']);
  });
});
