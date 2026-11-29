/**
 * One push to every reachable phone of one person (granted permission,
 * active token). Stale tokens are retired. Best effort: never throws.
 */
import { logger } from '../../lib/logger.js';
import { serviceClient } from '../../lib/supabase.js';
import { pushProvider, type PushMessage } from './provider.js';

export async function pushToUser(userId: string, msg: Omit<PushMessage, 'token'>): Promise<number> {
  try {
    const svc = serviceClient();
    const { data } = await svc.from('devices').select('id, push_token, permission_state').eq('user_id', userId).eq('token_state', 'active');
    let sent = 0;
    for (const d of (data ?? []) as Array<Record<string, unknown>>) {
      if (!d.push_token || !(d.permission_state === 'granted' || d.permission_state === 'provisional')) continue;
      const r = await pushProvider().send({ ...msg, token: String(d.push_token) });
      if (r.status === 'accepted') sent++;
      else if (r.status === 'invalid_token') await svc.from('devices').update({ token_state: 'stale' }).eq('id', d.id as string);
    }
    return sent;
  } catch (err) {
    logger.warn({ err: (err as Error).message }, 'push to user failed');
    return 0;
  }
}
