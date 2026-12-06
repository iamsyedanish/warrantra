/**
 * Home inventory report (Pro): one PDF listing everything the person owns,
 * with photos, serial numbers, what they paid, warranties and receipts, ready
 * to send to an insurer after a theft, fire or flood. Optionally followed by
 * the receipts themselves. Facts only: what they entered or confirmed.
 */
import PDFKit from 'pdfkit';
import { PDFDocument, StandardFonts, rgb } from 'pdf-lib';
import sharp from 'sharp';
import { AppError, check } from '../lib/errors.js';
import type { Lang } from '../lib/i18n.js';
import { BUCKETS, serviceClient, type Db } from '../lib/supabase.js';
import { langOfUser } from './locale.js';
import { getSetting } from './ops.service.js';

type Row = Record<string, unknown>;

const MAX_ITEMS = 2000;
/** Receipts appended after the list; beyond these, the report says they're in the Vault. */
const MAX_RECEIPTS = 300;
const MAX_RECEIPT_BYTES = 60 * 1024 * 1024;

const T: Record<Lang, Record<string, string>> = {
  en: {
    title: 'Home inventory', for: 'Prepared by {0}', prepared: 'Prepared on {0} with Warrantra',
    items: 'Items', value: 'Total paid', receipts: 'With a receipt', photos: 'With a photo',
    note: 'Prices are what was paid at purchase, not replacement values. "Estimated" marks a price the owner entered without a receipt. Details were entered or confirmed by the owner.',
    disclaimer: 'Warrantra is not an insurer and does not value property or decide claims.',
    uncategorised: 'Other', brandModel: 'Brand / model', serial: 'Serial number', bought: 'Bought', paid: 'Paid',
    estimated: 'estimated', warranty: 'Warranty', until: 'until {0}', lifetime: 'lifetime', expired: 'ended {0}',
    receipt: 'Receipt', receiptPage: 'attached, page {0}', receiptYes: 'in the owner’s records', receiptNo: 'none on file',
    qty: '{0} pieces', appendix: 'Receipts', appendixFor: 'Receipt: {0}',
    left: '{0} more receipts are in the owner’s Warrantra vault (not included: the report would be too large).',
    page: 'Page {0} of {1}', none: 'No items yet.',
  },
  fr: {
    title: 'Inventaire du logement', for: 'Établi par {0}', prepared: 'Établi le {0} avec Warrantra',
    items: 'Articles', value: 'Total payé', receipts: 'Avec un justificatif', photos: 'Avec une photo',
    note: 'Les prix sont ceux payés à l’achat, pas des valeurs de remplacement. « Estimé » signale un prix saisi sans justificatif. Les informations ont été saisies ou confirmées par le propriétaire.',
    disclaimer: 'Warrantra n’est pas un assureur et n’évalue pas les biens ni les sinistres.',
    uncategorised: 'Autres', brandModel: 'Marque / modèle', serial: 'Numéro de série', bought: 'Acheté', paid: 'Payé',
    estimated: 'estimé', warranty: 'Garantie', until: 'jusqu’au {0}', lifetime: 'à vie', expired: 'terminée le {0}',
    receipt: 'Justificatif', receiptPage: 'joint, page {0}', receiptYes: 'dans les dossiers du propriétaire', receiptNo: 'aucun',
    qty: '{0} pièces', appendix: 'Justificatifs', appendixFor: 'Justificatif : {0}',
    left: '{0} autres justificatifs sont dans le coffre Warrantra du propriétaire (non joints : le rapport serait trop volumineux).',
    page: 'Page {0} sur {1}', none: 'Aucun article pour l’instant.',
  },
  de: {
    title: 'Hausratsinventar', for: 'Erstellt von {0}', prepared: 'Erstellt am {0} mit Warrantra',
    items: 'Gegenstände', value: 'Insgesamt bezahlt', receipts: 'Mit Beleg', photos: 'Mit Foto',
    note: 'Die Preise sind Kaufpreise, keine Wiederbeschaffungswerte. „Geschätzt“ kennzeichnet einen Preis ohne Beleg. Die Angaben wurden vom Eigentümer eingegeben oder bestätigt.',
    disclaimer: 'Warrantra ist keine Versicherung und bewertet weder Gegenstände noch Schäden.',
    uncategorised: 'Sonstiges', brandModel: 'Marke / Modell', serial: 'Seriennummer', bought: 'Gekauft', paid: 'Bezahlt',
    estimated: 'geschätzt', warranty: 'Garantie', until: 'bis {0}', lifetime: 'lebenslang', expired: 'abgelaufen am {0}',
    receipt: 'Beleg', receiptPage: 'beigefügt, Seite {0}', receiptYes: 'in den Unterlagen des Eigentümers', receiptNo: 'keiner',
    qty: '{0} Stück', appendix: 'Belege', appendixFor: 'Beleg: {0}',
    left: '{0} weitere Belege liegen im Warrantra-Tresor des Eigentümers (nicht beigefügt: der Bericht wäre zu groß).',
    page: 'Seite {0} von {1}', none: 'Noch keine Gegenstände.',
  },
};
/** Category names in the report's language (the categories table is English). */
const CATEGORY: Record<string, [string, string]> = {
  electronics: ['Électronique', 'Elektronik'], appliances: ['Électroménager', 'Haushaltsgeräte'], computers: ['Ordinateurs', 'Computer'],
  phones_tablets: ['Téléphones et tablettes', 'Handys und Tablets'], gaming: ['Jeux vidéo', 'Gaming'], audio: ['Audio', 'Audio'],
  cameras: ['Appareils photo', 'Kameras'], furniture: ['Meubles', 'Möbel'], tools: ['Outils', 'Werkzeug'], automotive: ['Auto', 'Auto'],
  home: ['Maison', 'Wohnen'], kitchen: ['Cuisine', 'Küche'], wearables: ['Objets connectés', 'Wearables'], other: ['Autres', 'Sonstiges'],
};
export const categoryName = (slug: string | null, name: string | null, lang: Lang): string | null =>
  lang === 'en' || !slug || !CATEGORY[slug] ? name : CATEGORY[slug]![lang === 'fr' ? 0 : 1];

const fill = (s: string, ...v: Array<string | number>) => v.reduce<string>((a, x, i) => a.replace(`{${i}}`, String(x)), s);

/** The built-in PDF fonts only cover Western European letters: others are spelled without accents or replaced. */
export function pdfSafe(s: string): string {
  const win = /[ -~ -ÿ–—‘’‚“”„•…€]/;
  let out = '';
  for (const ch of s.replace(/[\r\n\t]+/g, ' ')) {
    if (win.test(ch)) out += ch;
    else {
      const plain = ch.normalize('NFKD').replace(/[̀-ͯ]/g, '');
      out += [...plain].every((c) => win.test(c)) && plain ? plain : '?';
    }
  }
  return out;
}

export interface InventoryItem {
  id: string;
  name: string;
  brand: string | null;
  model_number: string | null;
  serial_number: string | null;
  retailer_name: string | null;
  purchase_date: string | null;
  purchase_price: number | null;
  price_is_estimated: boolean;
  currency: string | null;
  quantity: number;
  category: string | null;
  warranty_end: string | null;
  warranty_lifetime: boolean;
  receipts: Array<{ id: string; storage_path: string; mime: string }>;
  photo: { storage_path: string; mime: string } | null;
}

/** Money in the person's number format, with the currency code ("EUR 829.99"): the built-in PDF font has no usable € glyph, and codes keep mixed currencies clear. */
export function money(amount: number, currency: string, lang: Lang): string {
  try {
    return new Intl.NumberFormat(lang === 'en' ? 'en-US' : lang === 'fr' ? 'fr-FR' : 'de-DE', { style: 'currency', currency, currencyDisplay: 'code' }).format(amount)
      .replace(/ | /g, ' ');
  } catch {
    return `${amount.toFixed(2)} ${currency}`;
  }
}

export function fmtDay(iso: string, lang: Lang): string {
  const d = new Date(`${iso.slice(0, 10)}T12:00:00Z`);
  return new Intl.DateTimeFormat(lang === 'en' ? 'en-US' : lang === 'fr' ? 'fr-FR' : 'de-DE', { day: 'numeric', month: 'short', year: 'numeric', timeZone: 'UTC' })
    .format(d);
}

/** Totals per currency (items in several currencies are never added together). */
export function totals(items: InventoryItem[]): Array<{ currency: string; amount: number }> {
  const by = new Map<string, number>();
  for (const i of items) {
    if (i.purchase_price == null || !i.currency) continue;
    by.set(i.currency, (by.get(i.currency) ?? 0) + i.purchase_price * Math.max(1, i.quantity));
  }
  return [...by.entries()].map(([currency, amount]) => ({ currency, amount: Math.round(amount * 100) / 100 })).sort((a, b) => b.amount - a.amount);
}

/** Everything the report lists: the person's own items they still have, newest purchase first in each category. */
export async function loadInventory(db: Db, userId: string, lang: Lang = 'en'): Promise<InventoryItem[]> {
  const items = check(await db.from('items')
    .select('id, name, brand, model_number, serial_number, retailer_name, purchase_date, purchase_price, price_is_estimated, currency, quantity, category_id, primary_image_attachment_id, purchase_group_id')
    .eq('user_id', userId).eq('lifecycle_state', 'owned').eq('archived', false)
    .order('purchase_date', { ascending: false, nullsFirst: false }).limit(MAX_ITEMS)) as Row[];
  if (!items.length) return [];
  const ids = items.map((i) => String(i.id));
  const groups = [...new Set(items.map((i) => i.purchase_group_id).filter(Boolean).map(String))];
  const FILE = 'id, storage_path, file_type, verified_mime_type, processing_state, deletion_state';
  const chunks = <T>(xs: T[], n = 200) => Array.from({ length: Math.ceil(xs.length / n) }, (_, k) => xs.slice(k * n, k * n + n));
  const [cats, cov, itemFiles, groupFiles] = await Promise.all([
    db.from('categories').select('id, slug, name'),
    Promise.all(chunks(ids).map((c) => db.from('warranties').select('item_id, end_date, term_kind').in('item_id', c).eq('contract_state', 'active'))),
    Promise.all(chunks(ids).map((c) => db.from('item_attachments').select(`item_id, role, attachments(${FILE})`).in('item_id', c))),
    Promise.all(chunks(groups).map((c) => db.from('purchase_attachments').select(`purchase_group_id, attachments(${FILE})`).in('purchase_group_id', c))),
  ]);
  const catName = new Map((check(cats) as Row[]).map((c) => [String(c.id), categoryName(c.slug as string | null, String(c.name), lang) ?? String(c.name)]));
  const warranties = cov.flatMap((r) => check(r) as Row[]);
  const usable = (a: Row | null | undefined): a is Row => !!a && a.processing_state === 'ready' && a.deletion_state === 'active' && !!a.verified_mime_type;
  const byItem = new Map<string, Array<{ role: string; a: Row }>>();
  for (const r of itemFiles.flatMap((x) => check(x) as unknown as Array<Row & { attachments: Row }>)) {
    if (!usable(r.attachments)) continue;
    const list = byItem.get(String(r.item_id)) ?? [];
    list.push({ role: String(r.role), a: r.attachments });
    byItem.set(String(r.item_id), list);
  }
  const byGroup = new Map<string, Row[]>();
  for (const r of groupFiles.flatMap((x) => check(x) as unknown as Array<Row & { attachments: Row }>)) {
    if (!usable(r.attachments)) continue;
    const list = byGroup.get(String(r.purchase_group_id)) ?? [];
    list.push(r.attachments);
    byGroup.set(String(r.purchase_group_id), list);
  }
  return items.map((i) => {
    const id = String(i.id);
    const files = byItem.get(id) ?? [];
    const isReceipt = (role: string, a: Row) => role === 'receipt' || a.file_type === 'receipt';
    const receipts = new Map<string, { id: string; storage_path: string; mime: string }>();
    for (const f of files) if (isReceipt(f.role, f.a)) receipts.set(String(f.a.id), { id: String(f.a.id), storage_path: String(f.a.storage_path), mime: String(f.a.verified_mime_type) });
    for (const a of byGroup.get(String(i.purchase_group_id ?? '')) ?? []) {
      if (a.file_type === 'receipt' || a.file_type === 'other') receipts.set(String(a.id), { id: String(a.id), storage_path: String(a.storage_path), mime: String(a.verified_mime_type) });
    }
    const images = files.filter((f) => String(f.a.verified_mime_type).startsWith('image/'));
    const photoFile = images.find((f) => String(f.a.id) === String(i.primary_image_attachment_id ?? ''))
      ?? images.find((f) => f.role === 'product_photo' || f.a.file_type === 'product_photo');
    const ws = warranties.filter((w) => String(w.item_id) === id);
    const ends = ws.map((w) => w.end_date).filter(Boolean).map(String).sort();
    return {
      id,
      name: String(i.name ?? ''),
      brand: (i.brand as string | null) ?? null,
      model_number: (i.model_number as string | null) ?? null,
      serial_number: (i.serial_number as string | null) ?? null,
      retailer_name: (i.retailer_name as string | null) ?? null,
      purchase_date: (i.purchase_date as string | null) ?? null,
      purchase_price: i.purchase_price == null ? null : Number(i.purchase_price),
      price_is_estimated: i.price_is_estimated === true,
      currency: (i.currency as string | null) ?? null,
      quantity: Number(i.quantity ?? 1) || 1,
      category: i.category_id ? catName.get(String(i.category_id)) ?? null : null,
      warranty_end: ends.at(-1) ?? null,
      warranty_lifetime: ws.some((w) => w.term_kind === 'lifetime'),
      receipts: [...receipts.values()],
      photo: photoFile ? { storage_path: String(photoFile.a.storage_path), mime: String(photoFile.a.verified_mime_type) } : null,
    };
  });
}

async function download(path: string): Promise<Buffer | null> {
  const dl = await serviceClient().storage.from(BUCKETS.files).download(path);
  if (dl.error || !dl.data) return null;
  return Buffer.from(await dl.data.arrayBuffer());
}

/** A small JPEG for the list (any photo sharp can read, HEIC included where supported). */
async function thumbnail(path: string): Promise<Buffer | null> {
  const buf = await download(path);
  if (!buf) return null;
  try {
    return await sharp(buf).rotate().resize(240, 240, { fit: 'inside', withoutEnlargement: true }).jpeg({ quality: 70 }).toBuffer();
  } catch {
    return null;
  }
}

/** Receipt images as JPEG of a printable size (phone photos are often 4,000 px and PNG screenshots huge). */
async function printable(buf: Buffer): Promise<Buffer | null> {
  try {
    return await sharp(buf).rotate().resize(1600, 2200, { fit: 'inside', withoutEnlargement: true }).jpeg({ quality: 78 }).toBuffer();
  } catch {
    return null;
  }
}

export interface ReportOptions { receipts: boolean; photos: boolean }

/** The list itself: cover summary, then items by category. */
export function renderList(items: InventoryItem[], o: {
  lang: Lang; owner: string | null; size: 'A4' | 'LETTER'; thumbs: Map<string, Buffer>; receiptPages: Map<string, number>; receiptsOmitted: number;
  withReceipts: boolean;
}): Promise<Buffer> {
  const L = T[o.lang];
  const day = (iso: string) => fmtDay(iso, o.lang);
  return new Promise((resolve, reject) => {
    const doc = new PDFKit({ size: o.size, margins: { top: 54, bottom: 60, left: 54, right: 54 }, info: { Title: L.title!, Producer: 'Warrantra' } });
    const chunks: Buffer[] = [];
    doc.on('data', (c: Buffer) => chunks.push(c));
    doc.on('end', () => resolve(Buffer.concat(chunks)));
    doc.on('error', reject);
    const W = doc.page.width - 108;
    const bottom = () => doc.page.height - 60;
    const ink = '#111111';
    const muted = '#5f6470';
    const accent = '#5b3fc4';

    doc.fillColor(accent).font('Helvetica-Bold').fontSize(24).text(pdfSafe(L.title!));
    doc.moveDown(0.2).fillColor(muted).font('Helvetica').fontSize(11);
    if (o.owner) doc.text(pdfSafe(fill(L.for!, o.owner)));
    doc.text(pdfSafe(fill(L.prepared!, day(new Date().toISOString()))));
    doc.moveDown(1);

    // Summary boxes.
    const sum = totals(items);
    const boxes: Array<[string, string]> = [
      [L.items!, String(items.length)],
      [L.value!, sum.length ? sum.map((t) => money(t.amount, t.currency, o.lang)).join(' + ') : '–'],
      [L.receipts!, `${items.filter((i) => i.receipts.length).length} / ${items.length}`],
      [L.photos!, `${items.filter((i) => i.photo).length} / ${items.length}`],
    ];
    const bw = (W - 3 * 10) / 4;
    const top = doc.y;
    // Labels can wrap ("INSGESAMT BEZAHLT"): every box grows to the tallest one.
    doc.font('Helvetica').fontSize(8.5);
    const labelH = Math.max(...boxes.map(([label]) => doc.heightOfString(pdfSafe(label.toUpperCase()), { width: bw - 20, characterSpacing: 0.6 })));
    doc.font('Helvetica-Bold');
    const valueH = Math.max(...boxes.map(([, value]) => doc.fontSize(value.length > 16 ? 10 : 14).heightOfString(pdfSafe(value), { width: bw - 20 })));
    const boxH = 10 + labelH + 6 + valueH + 10;
    boxes.forEach(([label, value], k) => {
      const x = 54 + k * (bw + 10);
      doc.roundedRect(x, top, bw, boxH, 8).fillColor('#f3f1fb').fill();
      doc.fillColor(muted).font('Helvetica').fontSize(8.5).text(pdfSafe(label.toUpperCase()), x + 10, top + 10, { width: bw - 20, characterSpacing: 0.6 });
      doc.fillColor(ink).font('Helvetica-Bold').fontSize(value.length > 16 ? 10 : 14).text(pdfSafe(value), x + 10, top + 10 + labelH + 6, { width: bw - 20 });
    });
    doc.x = 54;
    doc.y = top + boxH + 16;
    doc.fillColor(muted).font('Helvetica').fontSize(9).text(pdfSafe(`${L.note} ${L.disclaimer}`), { width: W });
    doc.moveDown(1.2);

    if (!items.length) {
      doc.fillColor(ink).fontSize(12).text(pdfSafe(L.none!));
      doc.end();
      return;
    }

    // By category, the biggest first; "Other" last.
    const groups = new Map<string, InventoryItem[]>();
    for (const i of items) {
      const k = i.category ?? '';
      groups.set(k, [...(groups.get(k) ?? []), i]);
    }
    const order = [...groups.keys()].sort((a, b) => (a === '' ? 1 : b === '' ? -1 : (groups.get(b)!.length - groups.get(a)!.length) || a.localeCompare(b)));
    const thumb = 64;
    for (const cat of order) {
      const list = groups.get(cat)!;
      if (doc.y + 110 > bottom()) doc.addPage();
      doc.fillColor(accent).font('Helvetica-Bold').fontSize(13).text(pdfSafe(`${cat || L.uncategorised} (${list.length})`), 54, doc.y, { width: W });
      doc.moveTo(54, doc.y + 3).lineTo(54 + W, doc.y + 3).lineWidth(0.6).strokeColor('#d9d5ee').stroke();
      doc.moveDown(0.6);
      for (const i of list) {
        const lines: Array<[string, string]> = [];
        const bm = [i.brand, i.model_number].filter((x) => x && x.trim()).join(' · ');
        if (bm) lines.push([L.brandModel!, bm]);
        if (i.serial_number) lines.push([L.serial!, i.serial_number]);
        const bought = [i.purchase_date ? day(i.purchase_date) : null, i.retailer_name].filter(Boolean).join(' · ');
        if (bought) lines.push([L.bought!, bought]);
        if (i.purchase_price != null && i.currency) {
          lines.push([L.paid!, `${money(i.purchase_price, i.currency, o.lang)}${i.quantity > 1 ? ` × ${i.quantity}` : ''}${i.price_is_estimated ? ` (${L.estimated})` : ''}`]);
        }
        const today = new Date().toISOString().slice(0, 10);
        if (i.warranty_lifetime) lines.push([L.warranty!, L.lifetime!]);
        else if (i.warranty_end) lines.push([L.warranty!, fill(i.warranty_end >= today ? L.until! : L.expired!, day(i.warranty_end))]);
        const page = i.receipts.map((r) => o.receiptPages.get(r.id)).find((p) => p != null);
        lines.push([L.receipt!, page != null ? fill(L.receiptPage!, page) : i.receipts.length ? L.receiptYes! : L.receiptNo!]);

        const textX = 54 + thumb + 14;
        const textW = W - thumb - 14;
        doc.font('Helvetica-Bold').fontSize(11.5);
        const nameH = doc.heightOfString(pdfSafe(i.name), { width: textW });
        doc.font('Helvetica').fontSize(9.5);
        const linesH = lines.reduce((h, [k, v]) => h + doc.heightOfString(pdfSafe(`${k}: ${v}`), { width: textW }) + 1.5, 0);
        const h = Math.max(thumb, nameH + 4 + linesH) + 14;
        if (doc.y + h > bottom()) doc.addPage();
        const y = doc.y;
        const img = o.thumbs.get(i.id);
        if (img) {
          try {
            doc.image(img, 54, y, { fit: [thumb, thumb], align: 'center', valign: 'center' });
          } catch {
            doc.roundedRect(54, y, thumb, thumb, 6).fillColor('#f1f1f4').fill();
          }
        } else {
          doc.roundedRect(54, y, thumb, thumb, 6).fillColor('#f1f1f4').fill();
        }
        doc.fillColor(ink).font('Helvetica-Bold').fontSize(11.5).text(pdfSafe(i.name), textX, y, { width: textW });
        doc.moveDown(0.15);
        for (const [k, v] of lines) {
          doc.font('Helvetica').fontSize(9.5).fillColor(muted).text(pdfSafe(`${k}: `), textX, doc.y, { continued: true, width: textW })
            .fillColor(ink).text(pdfSafe(v));
          doc.y += 1.5;
        }
        doc.x = 54;
        doc.y = Math.max(doc.y, y + thumb) + 14;
      }
      doc.moveDown(0.4);
    }
    if (o.receiptsOmitted > 0) {
      if (doc.y + 40 > bottom()) doc.addPage();
      doc.fillColor(muted).font('Helvetica').fontSize(9.5).text(pdfSafe(fill(L.left!, o.receiptsOmitted)), 54, doc.y, { width: W });
    }
    doc.end();
  });
}

/** Builds the report and returns a short-lived download link. Pro only. */
export async function inventoryReport(db: Db, userId: string, opts: ReportOptions) {
  const svc = serviceClient();
  const plan = check(await svc.rpc('get_effective_plan_code', { p_user_id: userId })) as unknown as string | null;
  if (!plan || plan === 'free') {
    throw new AppError(402, 'plan_required', 'The home inventory report is part of Pro', { feature: 'inventory_report' });
  }
  const lang = await langOfUser(userId);
  const [items, prof] = await Promise.all([
    loadInventory(db, userId, lang),
    svc.from('profiles').select('display_name, country_code').eq('id', userId).maybeSingle(),
  ]);
  const profile = (prof.data ?? {}) as Row;
  const size = ['US', 'CA', 'MX', 'PH'].includes(String(profile.country_code ?? '').toUpperCase()) ? 'LETTER' : 'A4';

  // Photos, a few at a time.
  const thumbs = new Map<string, Buffer>();
  if (opts.photos) {
    const todo = items.filter((i) => i.photo);
    for (let k = 0; k < todo.length; k += 6) {
      await Promise.all(todo.slice(k, k + 6).map(async (i) => {
        const t = await thumbnail(i.photo!.storage_path);
        if (t) thumbs.set(i.id, t);
      }));
    }
  }

  // Receipts: downloaded once each (one receipt can cover several items).
  type Appendix = { id: string; title: string; kind: 'pdf' | 'image'; bytes: Buffer };
  const appendix: Appendix[] = [];
  let omitted = 0;
  if (opts.receipts) {
    const seen = new Set<string>();
    let total = 0;
    for (const i of items) {
      for (const r of i.receipts) {
        if (seen.has(r.id)) continue;
        seen.add(r.id);
        if (appendix.length >= MAX_RECEIPTS || total >= MAX_RECEIPT_BYTES) { omitted++; continue; }
        const raw = await download(r.storage_path);
        if (!raw) { omitted++; continue; }
        const bytes = r.mime === 'application/pdf' ? raw : await printable(raw);
        if (!bytes) { omitted++; continue; }
        total += bytes.length;
        appendix.push({ id: r.id, title: i.name, kind: r.mime === 'application/pdf' ? 'pdf' : 'image', bytes });
      }
    }
  }

  // The list is rendered twice when receipts are attached: first to learn how
  // many pages it takes, then with each item's receipt page number filled in.
  const base = { lang, owner: (profile.display_name as string | null) ?? null, size: size as 'A4' | 'LETTER', thumbs, receiptsOmitted: omitted, withReceipts: opts.receipts } as const;
  let listPdf = await renderList(items, { ...base, receiptPages: new Map() });
  const out = await PDFDocument.create();
  const pageSize: [number, number] = size === 'A4' ? [595.28, 841.89] : [612, 792];
  const receiptPages = new Map<string, number>();
  const prepared: Array<{ a: Appendix; pages: number; src?: PDFDocument }> = [];
  for (const a of appendix) {
    if (a.kind === 'pdf') {
      try {
        const src = await PDFDocument.load(a.bytes, { ignoreEncryption: true });
        prepared.push({ a, pages: src.getPageCount(), src });
      } catch { omitted++; }
    } else prepared.push({ a, pages: 1 });
  }
  if (prepared.length) {
    let listPages = (await PDFDocument.load(listPdf)).getPageCount();
    for (let pass = 0; pass < 2; pass++) {
      let next = listPages + 1;
      receiptPages.clear();
      for (const p of prepared) { receiptPages.set(p.a.id, next); next += p.pages; }
      listPdf = await renderList(items, { ...base, receiptsOmitted: omitted, receiptPages });
      const now = (await PDFDocument.load(listPdf)).getPageCount();
      if (now === listPages) break;
      listPages = now;
    }
  }

  const list = await PDFDocument.load(listPdf);
  (await out.copyPages(list, list.getPageIndices())).forEach((p) => out.addPage(p));
  const font = await out.embedFont(StandardFonts.Helvetica);
  const bold = await out.embedFont(StandardFonts.HelveticaBold);
  const L = T[lang];
  for (const p of prepared) {
    const caption = pdfSafe(fill(L.appendixFor!, p.a.title)).slice(0, 110);
    if (p.src) {
      // Each receipt page is redrawn a little smaller under its caption, so
      // the caption never covers the top of the receipt.
      const embedded = await out.embedPages(p.src.getPages());
      embedded.forEach((e, k) => {
        const page = out.addPage([e.width, e.height]);
        const band = 26;
        const scale = (e.height - band - 4) / e.height;
        page.drawPage(e, { x: (e.width * (1 - scale)) / 2, y: 0, xScale: scale, yScale: scale });
        page.drawText(k === 0 ? caption : pdfSafe(`${caption} (${k + 1}/${embedded.length})`).slice(0, 120),
          { x: 12, y: e.height - 17, size: 9, font: bold, color: rgb(0.36, 0.25, 0.77) });
      });
    } else {
      const img = await out.embedJpg(p.a.bytes);
      const page = out.addPage(pageSize);
      const [w, h] = pageSize;
      page.drawText(caption, { x: 54, y: h - 54, size: 11, font: bold, color: rgb(0.36, 0.25, 0.77) });
      const scale = Math.min((w - 108) / img.width, (h - 140) / img.height, 1);
      page.drawImage(img, { x: (w - img.width * scale) / 2, y: h - 76 - img.height * scale, width: img.width * scale, height: img.height * scale });
    }
  }
  // Page numbers on every page, receipts included.
  const count = out.getPageCount();
  out.getPages().forEach((pg, k) => {
    const { width } = pg.getSize();
    const label = pdfSafe(`Warrantra · ${L.title} · ${fill(L.page!, k + 1, count)}`);
    pg.drawText(label, { x: width / 2 - font.widthOfTextAtSize(label, 8) / 2, y: 24, size: 8, font, color: rgb(0.45, 0.47, 0.52) });
  });
  out.setTitle(L.title!);
  out.setProducer('Warrantra');
  const bytes = Buffer.from(await out.save());

  const id = crypto.randomUUID();
  const path = `${userId}/inventory/${id}.pdf`;
  const up = await svc.storage.from(BUCKETS.claimPacks).upload(path, bytes, { contentType: 'application/pdf', upsert: false });
  if (up.error) throw new AppError(502, 'storage_error', 'Could not store the report');
  const ttl = Number(await getSetting('signed_url_ttl_seconds', 300));
  const fileName = `warrantra-inventory-${new Date().toISOString().slice(0, 10)}.pdf`;
  const signed = await svc.storage.from(BUCKETS.claimPacks).createSignedUrl(path, ttl, { download: fileName });
  return {
    url: signed.data?.signedUrl ?? null,
    expires_in_seconds: ttl,
    file_name: fileName,
    items: items.length,
    pages: count,
    receipts_attached: prepared.length,
    receipts_omitted: omitted,
    byte_size: bytes.length,
  };
}
