/**
 * Recall alerts. Public safety recalls (US CPSC, EU Safety Gate) are copied in
 * daily and matched against what people own.
 *
 * A match needs the brand. With a matching model number or barcode it is
 * "likely" (strength 'model') and new recalls send a push; with only the brand
 * and a product word in common it is "possible" (strength 'name') and is shown
 * in the app without a push. Nobody is told an item is recalled for certain:
 * they check the model against the official notice and say whether it's theirs.
 */
import { check } from '../lib/errors.js';
import { logger } from '../lib/logger.js';
import { t } from '../lib/i18n.js';
import { serviceClient } from '../lib/supabase.js';
import type { Db } from '../lib/supabase.js';
import { langOfUser } from './locale.js';
import { pushToUser } from './push/notify-user.js';

type Row = Record<string, unknown>;

// ── Normalising ─────────────────────────────────────────────────────────

const COMPANY_FORMS = /\b(gmbh|inc|llc|ltd|co|corp|corporation|company|ag|se|sa|srl|bv|plc|limited|kg)\b/g;

/** Same as the items.brand_key column: lower case, company forms dropped, letters and digits only. */
export function brandKey(s: string | null | undefined): string | null {
  const k = (s ?? '').toLowerCase().replace(COMPANY_FORMS, ' ').replace(/[^a-z0-9]/g, '');
  return k || null;
}

/** A model number compared without spaces, dashes or case: "WH-1000 XM5" = "wh1000xm5". */
export function modelKey(s: string | null | undefined): string | null {
  const k = (s ?? '').toLowerCase().replace(/[^a-z0-9]/g, '');
  return k.length >= 3 ? k : null;
}

function words(s: string | null | undefined): string[] {
  return (s ?? '').toLowerCase().split(/[^a-z0-9]+/).filter(Boolean);
}

/** Words that say nothing about what the product is. */
const STOP = new Set([
  'the', 'and', 'for', 'with', 'from', 'due', 'risk', 'risks', 'recall', 'recalls', 'recalled', 'hazard', 'hazards',
  'serious', 'injury', 'injuries', 'fire', 'burn', 'burns', 'shock', 'death', 'product', 'products', 'model', 'models',
  'sold', 'units', 'about', 'can', 'pose', 'posing', 'poses', 'may', 'new', 'set', 'pack', 'kit', 'inch', 'black', 'white',
  'grey', 'gray', 'blue', 'red', 'green', 'pink', 'silver', 'gold', 'small', 'large', 'mini', 'pro', 'plus', 'max', 'series',
  'serie', 'edition', 'version', 'type', 'brand', 'unknown', 'generic', 'other', 'others', 'various', 'its', 'their', 'your',
  // Who or where it's for, or how it's powered: true of many different products.
  'baby', 'babies', 'kids', 'kid', 'child', 'children', 'childrens', 'infant', 'infants', 'toddler', 'toddlers', 'youth', 'adult',
  'adults', 'women', 'womens', 'mens', 'girls', 'boys', 'home', 'household', 'outdoor', 'indoor', 'portable', 'electric',
  'electrical', 'digital', 'wireless', 'smart', 'original', 'classic', 'gift', 'gifts', 'premium', 'deluxe', 'sets', 'unit',
  'million', 'more', 'than', 'manufactured', 'made', 'china', 'sold', 'exclusively', 'amazon', 'online', 'store', 'stores',
]);

/** Singular, so "dishwashers" meets "dishwasher". */
function stem(w: string): string {
  if (w.length > 4 && w.endsWith('ies')) return `${w.slice(0, -3)}y`;
  if (w.length > 4 && w.endsWith('es') && /(sh|ch|x|ss)es$/.test(w)) return w.slice(0, -2);
  if (w.length > 3 && w.endsWith('s') && !w.endsWith('ss')) return w.slice(0, -1);
  return w;
}

/** Words that say what a product is ("dishwasher", "speaker"), not brand or model codes. */
function productWords(s: string | null | undefined, skip: Set<string>): Set<string> {
  const out = new Set<string>();
  for (const w of words(s)) {
    if (w.length < 4 || STOP.has(w) || /\d/.test(w) || skip.has(w)) continue;
    out.add(stem(w));
  }
  return out;
}

/** "17-digit", "12-inch", "2024model", "40v": numbers with a unit or word, not model codes. */
const MEASURE = /^\d+(digit|digits|inch|inches|in|ft|feet|foot|mm|cm|m|pc|pcs|pack|piece|pieces|year|years|yr|month|months|week|weeks|day|days|volt|volts|v|w|watt|watts|lb|lbs|oz|kg|g|l|ml|amp|amps|mah|ah|hp|mph|count|ct|model|models|slice|quart|qt|gallon|gal|percent|st|nd|rd|th|s)$/;

/** Model-like codes in free text: letters and digits mixed, 4+ characters ("S500", "WH1000XM5"). */
function codesIn(s: string | null | undefined): string[] {
  const out: string[] = [];
  for (const raw of (s ?? '').split(/[\s,;:()/]+/)) {
    const k = modelKey(raw);
    if (!k || k.length < 4 || !/[a-z]/.test(k) || !/\d/.test(k) || MEASURE.test(k)) continue;
    out.push(k);
  }
  return out;
}

function searchKeys(...texts: Array<string | null | undefined>): string[] {
  const keys = new Set<string>();
  for (const text of texts) {
    const ws = words((text ?? '').replace(COMPANY_FORMS, ' '));
    ws.forEach((w, i) => {
      if (w.length >= 2) keys.add(w);
      if (i + 1 < ws.length) keys.add(w + ws[i + 1]);
    });
  }
  return [...keys].slice(0, 400);
}

const cut = (s: string | null | undefined, n: number) => {
  const v = (s ?? '').replace(/\s+/g, ' ').trim();
  return v ? v.slice(0, n) : null;
};

// ── Sources ────────────────────────────────────────────────────────────

export type RecallRecord = {
  source: 'cpsc' | 'eu_safety_gate';
  source_ref: string;
  region: 'US' | 'EU';
  published_on: string;
  title: string;
  brand: string | null;
  brand_key: string | null;
  product_name: string | null;
  product_type: string | null;
  models: string[];
  model_keys: string[];
  barcodes: string[];
  search_keys: string[];
  hazard: string | null;
  remedy: string | null;
  risk_level: string | null;
  url: string | null;
  image_url: string | null;
};

const UA = 'Warrantra recall alerts';

async function getText(url: string): Promise<string> {
  const r = await fetch(url, { headers: { 'User-Agent': UA }, signal: AbortSignal.timeout(60_000) });
  if (!r.ok) throw new Error(`recall_fetch_${r.status}`);
  return r.text();
}

/** One CPSC recall (saferproducts.gov JSON) as a record. */
export function fromCpsc(r: any): RecallRecord | null {
  const ref = String(r?.RecallNumber ?? r?.RecallID ?? '').trim();
  const title = cut(r?.Title, 500);
  const date = String(r?.RecallDate ?? '').slice(0, 10);
  if (!ref || !title || !/^\d{4}-\d{2}-\d{2}$/.test(date)) return null;
  const products = (r.Products ?? []) as Array<Record<string, string>>;
  // "Fidlock GmbH, of Hannover, Germany": the company, not where it is.
  const makers = [...(r.Manufacturers ?? []), ...(r.Importers ?? []), ...(r.Distributors ?? [])]
    .map((m: Record<string, string>) => (m?.Name ?? '').split(/,\s*of\s/i)[0]?.trim()).filter(Boolean) as string[];
  // "Bose Recalls Battery Packs…": the recalling company, usually the brand.
  const recaller = /^(.+?)\s+(?:Expands\s+Recall|Recalls|Recall)\b/.exec(title)?.[1] ?? null;
  const brand = cut(recaller ?? makers[0], 200);
  const models = products.map((p) => p.Model).filter((m): m is string => !!m && !!m.trim()).flatMap((m) => m.split(/[,;]/)).map((m) => m.trim()).filter(Boolean);
  const productName = cut(products.map((p) => p.Name).filter(Boolean).join('; '), 500);
  const description = String(r.Description ?? '');
  const modelKeys = new Set<string>([...models.map(modelKey).filter((k): k is string => !!k), ...codesIn(description), ...codesIn(productName)]);
  const barcodes = ((r.ProductUPCs ?? []) as Array<Record<string, string>>).map((u) => (u?.UPC ?? '').replace(/\D/g, '')).filter((u) => u.length >= 8);
  return {
    source: 'cpsc',
    source_ref: ref,
    region: 'US',
    published_on: date,
    title,
    brand,
    brand_key: brandKey(brand),
    product_name: productName,
    product_type: cut(products.map((p) => p.Type).filter(Boolean).join('; '), 200),
    models: models.slice(0, 50),
    model_keys: [...modelKeys].slice(0, 100),
    barcodes: barcodes.slice(0, 50),
    search_keys: searchKeys(brand, ...makers, recaller, title, productName),
    hazard: cut(((r.Hazards ?? []) as Array<Record<string, string>>).map((h) => h.Name).join(' '), 4000),
    remedy: cut(((r.Remedies ?? []) as Array<Record<string, string>>).map((h) => h.Name).join(' '), 4000),
    risk_level: null,
    url: cut(r.URL, 2048),
    image_url: cut(((r.Images ?? []) as Array<Record<string, string>>)[0]?.URL, 2048),
  };
}

const decode = (s: string) => s
  .replace(/<!\[CDATA\[([\s\S]*?)\]\]>/g, '$1')
  .replace(/&lt;/g, '<').replace(/&gt;/g, '>').replace(/&quot;/g, '"').replace(/&apos;/g, "'")
  .replace(/&#(\d+);/g, (_, n) => String.fromCodePoint(Number(n)))
  .replace(/&#x([0-9a-f]+);/gi, (_, n) => String.fromCodePoint(parseInt(n, 16)))
  .replace(/&amp;/g, '&');

function tag(block: string, name: string): string | null {
  const m = new RegExp(`<${name}(?:\\s[^>]*)?>([\\s\\S]*?)</${name}>`).exec(block);
  if (!m) return null;
  const v = decode(m[1] ?? '').replace(/<[^>]+>/g, ' ').trim();
  return v || null;
}

/**
 * Safety Gate runs its fields together ("…: RetailerCategory of measure(s): …")
 * and sometimes sentences too ("weight).Lead"). One field per line, and a
 * space after each full stop.
 */
export function tidySafetyGate(s: string | null | undefined): string | null {
  if (!s) return null;
  return s
    .replace(/\s*(Category of measure\(s\):|Date of entry into force:|Type of economic operator)/g, '\n$1')
    .replace(/([a-z)\]%])\.([A-Z])/g, '$1. $2')
    .replace(/^\n+/, '')
    .trim();
}

/** Like [cut], keeping line breaks. */
const cutLines = (s: string | null | undefined, n: number) => {
  const v = (s ?? '').split('\n').map((l) => l.replace(/\s+/g, ' ').trim()).filter(Boolean).join('\n');
  return v ? v.slice(0, n) : null;
};

/** One EU Safety Gate alert (a <notifications> block of a weekly report) as a record. */
export function fromSafetyGate(block: string): RecallRecord | null {
  const ref = tag(block, 'caseNumber') ?? tag(block, 'reference');
  const pub = tag(block, 'publicationDate');
  const m = pub ? /^(\d{2})-(\d{2})-(\d{4})/.exec(pub) : null;
  if (!ref || !m) return null;
  const brand = cut(tag(block, 'brand'), 200);
  const name = cut(tag(block, 'name'), 300);
  const product = cut(tag(block, 'product'), 200);
  const category = cut(tag(block, 'category'), 200);
  const modelText = tag(block, 'type_numberOfModel') ?? '';
  const models = modelText.split(/[,;\n]| \/ /).map((x) => x.trim()).filter(Boolean);
  const modelKeys = new Set<string>([...models.map(modelKey).filter((k): k is string => !!k), ...codesIn(name)]);
  const barcodes = (tag(block, 'barcode') ?? '').split(/[\s,;]+/).map((b) => b.replace(/\D/g, '')).filter((b) => b.length >= 8);
  const noBrand = !brand || /^(unknown|no brand|none|n\/a|-)$/i.test(brand);
  const title = cut([noBrand ? null : brand, name ?? product].filter(Boolean).join(' – ') || product || 'Product safety alert', 500)!;
  const picture = /<picture>([\s\S]*?)<\/picture>/.exec(block)?.[1]?.trim();
  return {
    source: 'eu_safety_gate',
    source_ref: ref.slice(0, 120),
    region: 'EU',
    published_on: `${m[3]}-${m[2]}-${m[1]}`,
    title,
    brand: noBrand ? null : brand,
    brand_key: noBrand ? null : brandKey(brand),
    product_name: cut([product, name].filter(Boolean).join(': '), 500),
    product_type: cut([category, product].filter(Boolean).join(' · '), 200),
    models: models.slice(0, 50),
    model_keys: [...modelKeys].slice(0, 100),
    barcodes: barcodes.slice(0, 50),
    search_keys: noBrand ? [] : searchKeys(brand),
    hazard: cut(tidySafetyGate([tag(block, 'riskType'), tag(block, 'danger')].filter(Boolean).join(': ')), 4000),
    remedy: cutLines(tidySafetyGate(tag(block, 'measures')), 4000),
    risk_level: cut(tag(block, 'level'), 120),
    url: cut(tag(block, 'reference'), 2048),
    image_url: picture ? cut(decode(picture), 2048) : null,
  };
}

export function parseSafetyGateReport(xml: string): RecallRecord[] {
  const out: RecallRecord[] = [];
  for (const m of xml.matchAll(/<notifications(?:\s[^>]*)?>([\s\S]*?)<\/notifications>/g)) {
    const r = fromSafetyGate(m[1] ?? '');
    if (r) out.push(r);
  }
  return out;
}

/** Weekly reports listed newest first: [reference, url]. */
export function parseSafetyGateList(xml: string): Array<{ reference: string; url: string }> {
  const out: Array<{ reference: string; url: string }> = [];
  for (const m of xml.matchAll(/<weeklyReport>([\s\S]*?)<\/weeklyReport>/g)) {
    const reference = tag(m[1] ?? '', 'reference');
    const url = tag(m[1] ?? '', 'URL');
    if (reference && url) out.push({ reference, url });
  }
  return out;
}

// ── Matching ──────────────────────────────────────────────────────────

export type ItemForMatch = {
  id: string;
  user_id: string;
  name: string;
  brand: string | null;
  brand_key: string | null;
  model_number: string | null;
  sku: string | null;
  purchase_date: string | null;
};

type RecallForMatch = Pick<RecallRecord, 'brand_key' | 'title' | 'product_name' | 'product_type' | 'model_keys' | 'barcodes' | 'search_keys' | 'published_on'>;

/** How an item relates to a recall: 'model' (likely), 'name' (possible) or null. */
export function matchStrength(item: ItemForMatch, recall: RecallForMatch): 'model' | 'name' | null {
  const sku = (item.sku ?? '').replace(/\D/g, '');
  if (sku.length >= 8 && recall.barcodes.includes(sku)) return 'model';

  const bk = item.brand_key ?? brandKey(item.brand);
  if (!bk || bk.length < 2) return null;
  // A brand of 5+ letters also matches the start of a word: "Anker" in "AnkerWork".
  const brandMatches = recall.brand_key === bk || recall.search_keys.includes(bk)
    || (bk.length >= 5 && recall.search_keys.some((k) => k.length > bk.length && k.startsWith(bk)));
  if (!brandMatches) return null;

  const mk = modelKey(item.model_number);
  if (mk && mk.length >= 4) {
    for (const rk of recall.model_keys) {
      if (rk === mk) return 'model';
      // "WH1000XM5" on the item, "WH1000XM5B" in the notice (colour suffixes), or the other way round.
      if (rk.length >= 5 && mk.length >= 5 && (rk.startsWith(mk) || mk.startsWith(rk))) return 'model';
    }
  }

  // Brand only: the product words must meet ("dishwasher" and "Dishwashers").
  const brandWords = new Set(words(item.brand));
  const itemWords = productWords(item.name, brandWords);
  if (itemWords.size === 0) return null;
  const recallWords = productWords([recall.product_name, recall.product_type, recall.title].join(' '), brandWords);
  const shared = [...itemWords].some((w) => recallWords.has(w));
  if (!shared) return null;
  // A notice from long before the purchase is most likely about older stock.
  if (item.purchase_date && recall.published_on < shiftYears(item.purchase_date, -2)) return null;
  return 'name';
}

function shiftYears(date: string, n: number): string {
  const d = new Date(`${date}T00:00:00Z`);
  d.setUTCFullYear(d.getUTCFullYear() + n);
  return d.toISOString().slice(0, 10);
}

const ITEM_FIELDS = 'id, user_id, name, brand, brand_key, model_number, sku, purchase_date';

/** Records matches for newly stored recalls; pushes likely ones that are recent. */
async function matchRecalls(recalls: Array<RecallRecord & { id: string }>, opts: { notify: boolean }) {
  const svc = serviceClient();
  let created = 0;
  for (const r of recalls) {
    const base = [r.brand_key, ...r.search_keys].filter((k): k is string => !!k && k.length >= 2);
    // Brands that start a longer word ("anker" in "ankerwork"); see matchStrength.
    const prefixes = base.filter((k) => k.length >= 6).flatMap((k) => Array.from({ length: k.length - 5 }, (_, n) => k.slice(0, n + 5)));
    const keys = [...new Set([...base, ...prefixes])];
    const candidates: ItemForMatch[] = [];
    for (let i = 0; i < keys.length; i += 150) {
      candidates.push(...(check(await svc.from('items').select(ITEM_FIELDS).eq('lifecycle_state', 'owned')
        .in('brand_key', keys.slice(i, i + 150)).limit(2000)) as ItemForMatch[]));
    }
    if (r.barcodes.length) {
      candidates.push(...(check(await svc.from('items').select(ITEM_FIELDS).eq('lifecycle_state', 'owned')
        .in('sku', r.barcodes).limit(500)) as ItemForMatch[]));
    }
    const seen = new Set<string>();
    for (const item of candidates) {
      if (seen.has(item.id)) continue;
      seen.add(item.id);
      const strength = matchStrength(item, r);
      if (!strength) continue;
      const ins = await svc.from('recall_matches').upsert(
        { user_id: item.user_id, item_id: item.id, recall_id: r.id, strength },
        { onConflict: 'item_id,recall_id', ignoreDuplicates: true },
      ).select('id');
      const row = (ins.data as Row[] | null)?.[0];
      if (!row) continue;
      created++;
      if (opts.notify && strength === 'model') await notifyMatch(String(row.id), item, r);
    }
  }
  return created;
}

async function notifyMatch(matchId: string, item: ItemForMatch, recall: RecallRecord) {
  const svc = serviceClient();
  const prof = check(await svc.from('profiles').select('notification_preferences').eq('id', item.user_id).maybeSingle()) as Row | null;
  const prefs = (prof?.notification_preferences ?? {}) as Record<string, { enabled?: boolean }>;
  if (prefs.recall?.enabled === false) return;
  const lang = await langOfUser(item.user_id);
  await pushToUser(item.user_id, {
    title: t(lang, 'recall_push_title', { item: item.name.slice(0, 80) }),
    body: t(lang, recall.region === 'US' ? 'recall_push_body_us' : 'recall_push_body_eu'),
    data: { type: 'recall', item_id: item.id, match_id: matchId },
    channel: 'deadlines',
  });
  await svc.from('recall_matches').update({ notified_at: new Date().toISOString() }).eq('id', matchId);
}

/** Stores recalls; returns the ones that were new. */
async function store(records: RecallRecord[]): Promise<Array<RecallRecord & { id: string }>> {
  const svc = serviceClient();
  const fresh: Array<RecallRecord & { id: string }> = [];
  for (let i = 0; i < records.length; i += 200) {
    const res = await svc.from('product_recalls')
      .upsert(records.slice(i, i + 200), { onConflict: 'source,source_ref', ignoreDuplicates: true })
      .select('*');
    fresh.push(...(check(res) as Array<RecallRecord & { id: string }>));
  }
  return fresh;
}

async function cursorOf(source: string): Promise<string | null> {
  const row = check(await serviceClient().from('recall_sync_state').select('cursor').eq('source', source).maybeSingle()) as Row | null;
  return (row?.cursor as string | null) ?? null;
}

async function saveCursor(source: string, cursor: string) {
  check(await serviceClient().from('recall_sync_state')
    .upsert({ source, cursor, last_synced_at: new Date().toISOString(), updated_at: new Date().toISOString() }));
}

const daysAgo = (n: number) => new Date(Date.now() - n * 86_400_000).toISOString().slice(0, 10);

/** New recalls are pushed only while they're news; the first load of history is not. */
const notifyWithin = () => daysAgo(30);

export async function syncCpsc(): Promise<{ fetched: number; stored: number; matches: number }> {
  const cursor = await cursorOf('cpsc');
  const first = !cursor;
  // A week of overlap: CPSC sometimes publishes a recall with an earlier date.
  const from = cursor ? new Date(Date.parse(cursor) - 7 * 86_400_000).toISOString().slice(0, 10) : daysAgo(3 * 365);
  const body = await getText(`https://www.saferproducts.gov/RestWebServices/Recall?format=json&RecallDateStart=${from}`);
  const list = JSON.parse(body) as unknown[];
  const records = list.map(fromCpsc).filter((r): r is RecallRecord => !!r);
  const fresh = await store(records);
  // The first load is years of history: cheaper to check each item once (below).
  const matches = first ? 0
    : await matchRecalls(fresh.filter((r) => r.published_on >= notifyWithin()), { notify: true })
      + await matchRecalls(fresh.filter((r) => r.published_on < notifyWithin()), { notify: false });
  if (first) await recheckAllItems();
  const newest = records.reduce((m, r) => (r.published_on > m ? r.published_on : m), cursor ?? from);
  await saveCursor('cpsc', newest);
  return { fetched: records.length, stored: fresh.length, matches };
}

export async function syncSafetyGate(maxReports = 104): Promise<{ reports: number; stored: number; matches: number }> {
  const cursor = await cursorOf('eu_safety_gate');
  const first = !cursor;
  const list = parseSafetyGateList(await getText('https://ec.europa.eu/safety-gate-alerts/api/download/weeklyReport/list/xml/en'));
  // Newest first: take everything since the last report we read (two years on the first run).
  const idx = cursor ? list.findIndex((r) => r.reference === cursor) : -1;
  const todo = (idx >= 0 ? list.slice(0, idx) : list.slice(0, first ? maxReports : 4)).reverse();
  let stored = 0;
  let matches = 0;
  for (const rep of todo) {
    const records = parseSafetyGateReport(await getText(rep.url));
    const fresh = await store(records);
    stored += fresh.length;
    if (!first) matches += await matchRecalls(fresh.filter((r) => r.published_on >= notifyWithin()), { notify: true });
    if (!first) matches += await matchRecalls(fresh.filter((r) => r.published_on < notifyWithin()), { notify: false });
    await saveCursor('eu_safety_gate', rep.reference);
  }
  if (first) await recheckAllItems();
  return { reports: todo.length, stored, matches };
}

/** Every item is checked again on the next item run (after loading history). */
async function recheckAllItems() {
  await saveCursor('items', new Date(0).toISOString());
}

/** Daily: both sources. One failing doesn't stop the other. */
export async function syncRecalls() {
  const out: Record<string, unknown> = {};
  for (const [name, fn] of [['cpsc', syncCpsc], ['eu_safety_gate', () => syncSafetyGate()]] as const) {
    try {
      out[name] = await fn();
    } catch (err) {
      logger.warn({ err: (err as Error).message, source: name }, 'recall sync failed');
      out[name] = { error: (err as Error).message };
    }
  }
  return out;
}

/**
 * Items added or edited since the last run, checked against stored recalls.
 * No push: the person is in the app; the item and Home show it. Open matches
 * an edit no longer supports (a corrected model number, say) are removed.
 */
export async function checkChangedItems(limit = 500) {
  const svc = serviceClient();
  const since = (await cursorOf('items')) ?? new Date(0).toISOString();
  const items = check(await svc.from('items').select(`${ITEM_FIELDS}, updated_at, lifecycle_state`)
    .gt('updated_at', since).order('updated_at', { ascending: true }).limit(limit)) as Array<ItemForMatch & { updated_at: string; lifecycle_state: string }>;
  let created = 0;
  for (const item of items) created += await checkItem(item);
  const last = items[items.length - 1];
  if (last) await saveCursor('items', last.updated_at);
  return { checked: items.length, matches: created };
}

export async function checkItem(item: ItemForMatch & { lifecycle_state?: string }): Promise<number> {
  const svc = serviceClient();
  const current = new Map<string, 'model' | 'name'>();
  if (!item.lifecycle_state || item.lifecycle_state === 'owned') {
    const bk = item.brand_key ?? brandKey(item.brand);
    const sku = (item.sku ?? '').replace(/\D/g, '');
    const found: Array<RecallForMatch & { id: string }> = [];
    const fields = 'id, brand_key, title, product_name, product_type, model_keys, barcodes, search_keys, published_on';
    if (bk && bk.length >= 2) {
      found.push(...(check(await svc.from('product_recalls').select(fields).contains('search_keys', [bk]).limit(500)) as never[]));
      found.push(...(check(await svc.from('product_recalls').select(fields).eq('brand_key', bk).limit(500)) as never[]));
      // "Anker" in "AnkerWork…": the title starts a word with the brand.
      if (bk.length >= 5) found.push(...(check(await svc.from('product_recalls').select(fields).ilike('title', `%${bk}%`).limit(500)) as never[]));
    }
    if (sku.length >= 8) found.push(...(check(await svc.from('product_recalls').select(fields).contains('barcodes', [sku]).limit(50)) as never[]));
    for (const r of found) {
      if (current.has(r.id)) continue;
      const s = matchStrength(item, r);
      if (s) current.set(r.id, s);
    }
  }
  const existing = check(await svc.from('recall_matches').select('id, recall_id, state, strength').eq('item_id', item.id)) as Row[];
  let created = 0;
  for (const [recallId, strength] of current) {
    const had = existing.find((e) => e.recall_id === recallId);
    if (!had) {
      const ins = await svc.from('recall_matches').upsert({ user_id: item.user_id, item_id: item.id, recall_id: recallId, strength },
        { onConflict: 'item_id,recall_id', ignoreDuplicates: true }).select('id');
      if ((ins.data as Row[] | null)?.length) created++;
    } else if (had.strength !== strength && had.state === 'open') {
      await svc.from('recall_matches').update({ strength }).eq('id', had.id as string);
    }
  }
  const stale = existing.filter((e) => e.state === 'open' && !current.has(String(e.recall_id))).map((e) => String(e.id));
  if (stale.length) await svc.from('recall_matches').delete().in('id', stale);
  return created;
}

// ── For the app ───────────────────────────────────────────────────────

const MATCH_SELECT = 'id, item_id, strength, state, notified_at, decided_at, created_at, '
  + 'items(name, brand, model_number), '
  + 'product_recalls(id, source, region, published_on, title, brand, product_name, product_type, models, hazard, remedy, risk_level, url, image_url)';

/** EU Safety Gate measures, in plain words. Recalls come first; the rest says why it's off sale. */
const MEASURES: Array<[RegExp, string]> = [
  [/^recall of .* from (end|commercial) users/i, 'Recall: stop using it, and contact the seller or manufacturer about a refund, repair or replacement.'],
  [/^withdrawal of the product from the market/i, 'Taken off sale.'],
  [/^temporary ban/i, 'Temporarily banned from sale.'],
  [/^ban on the marketing/i, 'Banned from sale.'],
  [/^stop of sales/i, 'Sales stopped.'],
  [/listing.*online marketplace|listung.*online-marktplatz/i, 'Removed from online marketplaces.'],
  [/^warning (consumers|the seller)|^inform the seller/i, 'Warning issued about the risk.'],
  [/^import rejected/i, 'Stopped at the EU border.'],
  [/^destruction|^seizure/i, 'Stock destroyed or seized.'],
  [/prior conditions/i, 'Allowed on sale only under conditions.'],
  [/^measure not yet taken/i, ''],
];

/**
 * Safety Gate's "measures" field lists who did what and when ("Type of economic
 * operator…", "Category of measure(s): …", "Date of entry into force: …").
 * People need what it means for them: one line per kind of measure.
 */
export function plainRemedy(source: string | null | undefined, remedy: string | null | undefined): string | null {
  if (!remedy || source !== 'eu_safety_gate' || !/Category of measure/i.test(remedy)) return remedy ?? null;
  const lines: string[] = [];
  for (const m of remedy.matchAll(/Category of measure\(s\):\s*([^\n]+)/gi)) {
    const raw = m[1]!.trim().replace(/\.$/, '');
    const hit = MEASURES.find(([re]) => re.test(raw));
    const line = hit ? hit[1] : `${raw.charAt(0).toUpperCase()}${raw.slice(1)}.`;
    if (line && !lines.includes(line)) lines.push(line);
  }
  if (!lines.length) return null;
  const recall = lines.filter((l) => l.startsWith('Recall:'));
  const rest = lines.filter((l) => !l.startsWith('Recall:'));
  if (!recall.length) rest.push('If you have one, check the official notice before you use it again.');
  return [...recall, ...rest].join('\n');
}

function plainMatch<T extends Row | null>(m: T): T {
  const r = m?.product_recalls as Row | undefined;
  if (r) r.remedy = plainRemedy(r.source as string, r.remedy as string | null);
  return m;
}

/** The person's recall matches: open and confirmed ones, likely first. */
export async function listMatches(db: Db, opts: { itemId?: string; all?: boolean } = {}) {
  let q = db.from('recall_matches').select(MATCH_SELECT);
  if (opts.itemId) q = q.eq('item_id', opts.itemId);
  if (!opts.all) q = q.in('state', ['open', 'mine']);
  const rows = check(await q.order('created_at', { ascending: false }).limit(200)) as unknown as Row[];
  const rank = (r: Row) => (r.state === 'mine' ? 0 : r.strength === 'model' ? 1 : 2);
  return rows.map(plainMatch).sort((a, b) => rank(a) - rank(b));
}

export async function getMatch(db: Db, id: string) {
  return plainMatch(check(await db.from('recall_matches').select(MATCH_SELECT).eq('id', id).maybeSingle()) as Row | null);
}

export async function decide(db: Db, id: string, state: 'open' | 'mine' | 'not_mine' | 'resolved') {
  const res = check(await db.from('recall_matches')
    .update({ state, decided_at: state === 'open' ? null : new Date().toISOString() })
    .eq('id', id).select('id, state')) as Row[];
  return res[0] ?? null;
}

/** Action Center cards: one per open or confirmed recall. */
export async function recallActions(db: Db) {
  const rows = await listMatches(db).catch(() => [] as Row[]);
  return rows.map((m) => {
    const r = (m.product_recalls ?? {}) as Row;
    const i = (m.items ?? {}) as Row;
    return {
      kind: 'recall',
      priority: m.state === 'mine' || m.strength === 'model' ? 0 : 1,
      item_id: m.item_id,
      item_name: i.name ?? '',
      source_id: m.id,
      due_date: null,
      days_left: null,
      title: m.state === 'mine' ? 'Recalled: follow the official steps' : m.strength === 'model' ? 'Safety recall may affect this' : 'Possible safety recall',
      certainty: m.strength === 'model' ? 'likely' : 'possible',
      detail: r.title ?? null,
    };
  });
}
