/**
 * Receipts often print the store in capitals ("THE HOME DEPOT"). Store it as
 * "The Home Depot" so claim packs, reminders and timelines read naturally.
 * Names typed in mixed case are left exactly as they are.
 */
const KEEP_UPPER = new Set(['LG', 'HP', 'BJ', 'BJS', 'REI', 'TJ', 'QVC', 'CVS', 'JCP', 'USA', 'UK']);

export function tidyStoreName<T extends string | null | undefined>(s: T): T {
  if (typeof s !== 'string') return s;
  const t = s.trim();
  if (!t || t !== t.toUpperCase() || !/[A-Z]{2}/.test(t)) return t as T;
  return t
    .split(/(\s+)/)
    .map((w) => {
      if (/^\s+$/.test(w) || KEEP_UPPER.has(w.replace(/[^A-Za-z]/g, ''))) return w;
      return w.replace(/[A-Za-z][A-Za-z']*/g, (m) => m[0] + m.slice(1).toLowerCase());
    })
    .join('') as T;
}
