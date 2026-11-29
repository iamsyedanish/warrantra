// The person hears what happened to a forwarded email; duplicates stay quiet.
import './setup-env.js';
import { beforeEach, describe, expect, it, vi } from 'vitest';

vi.mock('../../src/lib/supabase.js', () => ({
  serviceClient: () => ({
    from: () => {
      const q = {
        select: () => q,
        eq: () => q,
        update: () => q,
        then: (r: (v: { data: unknown[] }) => unknown) => Promise.resolve(r({ data: [{ id: 'd1', push_token: 'tok', permission_state: 'granted' }] })),
      };
      return q;
    },
    storage: { from: () => ({}) },
  }),
  BUCKETS: { files: 'files' },
}));

const sent: { title: string; body: string; channel?: string; data: Record<string, string> }[] = [];
const { setPushProviderForTests } = await import('../../src/services/push/provider.js');
const { tellForwardResult } = await import('../../src/services/capture.service.js');

beforeEach(() => {
  sent.length = 0;
  setPushProviderForTests({ name: 'test', send: async (m) => (sent.push(m), { status: 'accepted', providerMessageId: null }) });
});

describe('forwarded email notifications', () => {
  it('says the receipt is ready, and opens the draft', async () => {
    await tellForwardResult('u1', 1, null, 'draft1');
    expect(sent).toEqual([expect.objectContaining({ title: 'Receipt received', channel: 'receipts', data: { type: 'forwarded', draft_id: 'draft1' } })]);
  });
  it('explains a refusal in plain words', async () => {
    await tellForwardResult('u1', 0, 'storage_full');
    expect(sent[0]).toMatchObject({ title: 'Forwarded email not saved', body: expect.stringContaining('storage is full') });
  });
  it('stays quiet for duplicates', async () => {
    await tellForwardResult('u1', 0, 'same_message_id');
    expect(sent).toEqual([]);
  });
});
