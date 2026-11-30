import { langOf, type Lang } from '../lib/i18n.js';
import { serviceClient } from '../lib/supabase.js';

/** Each person's app language (en when unknown). */
export async function langsOf(userIds: string[]): Promise<Map<string, Lang>> {
  const out = new Map<string, Lang>();
  if (userIds.length === 0) return out;
  const { data } = await serviceClient().from('profiles').select('id, locale').in('id', userIds);
  for (const r of (data ?? []) as Array<{ id: string; locale: string | null }>) out.set(r.id, langOf(r.locale));
  return out;
}

export async function langOfUser(userId: string | null | undefined): Promise<Lang> {
  if (!userId) return 'en';
  return (await langsOf([userId])).get(userId) ?? 'en';
}
