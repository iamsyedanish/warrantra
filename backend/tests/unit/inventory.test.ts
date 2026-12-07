// Home inventory report: the PDF text, money and totals, and the list layout.
import './setup-env.js';
import { PDFDocument } from 'pdf-lib';
import { describe, expect, it } from 'vitest';
import { pdfText, pickFont } from '../../src/lib/pdf-fonts.js';
import { categoryName, fmtDay, money, pdfSafe, renderList, totals, type InventoryItem } from '../../src/services/inventory.service.js';

const item = (o: Partial<InventoryItem>): InventoryItem => ({
  id: crypto.randomUUID(), name: 'Thing', brand: null, model_number: null, serial_number: null, retailer_name: null, purchase_date: null,
  purchase_price: null, price_is_estimated: false, currency: null, quantity: 1, category: null, warranty_end: null, warranty_lifetime: false,
  receipts: [], photo: null, ...o,
});
const opts = { lang: 'en' as const, owner: 'Sam', size: 'A4' as const, thumbs: new Map(), receiptPages: new Map(), receiptsOmitted: 0, withReceipts: false };

describe('inventory report', () => {
  it('keeps Western European letters and spells others without accents', () => {
    expect(pdfSafe('Bügeleisen – Café “neu”')).toBe('Bügeleisen – Café “neu”');
    expect(pdfSafe('Żółć')).toBe('Zó?c');
    expect(pdfSafe('東京')).toBe('??');
    expect(pdfSafe('a\nb')).toBe('a b');
  });

  it('writes money the way each language does', () => {
    expect(money(829.99, 'EUR', 'en')).toBe('€829.99');
    expect(money(829.99, 'EUR', 'de')).toBe('829,99 €');
    expect(money(1299, 'EUR', 'fr')).toBe('1 299,00 €');
    expect(money(799, 'USD', 'en')).toBe('$799.00');
  });

  it('PDF text: Roboto for Latin, Greek and Cyrillic; Noto for Chinese, Japanese and Korean; anything else "?"', () => {
    expect(pdfText('€ Żółć Привет Ελλάδα')).toBe('€ Żółć Привет Ελλάδα');
    expect(pdfText('東京 炊飯器 电饭煲 서울')).toBe('東京 炊飯器 电饭煲 서울');
    expect(pdfText('ไทย')).toBe('???');
    expect(pickFont('Sony WH-1000XM5 €')).toBeNull();
    expect(pickFont('象印 炊飯器 €199')?.face.name).toBe('CJK');
    expect(pickFont('삼성 냉장고')?.face.name).toBe('Hangul');
    // A Russian word next to Chinese: the CJK font has no Cyrillic.
    expect(pickFont('東京 Привет')?.text).toBe('東京 ??????');
  });

  it('a list with Chinese, Japanese and Korean names renders', async () => {
    const pdf = await renderList(
      ['象印 炊飯器 NP-ZW10', '小米 电饭煲', '삼성 냉장고', 'Sony WH-1000XM5'].map((name, n) => ({
        id: `i${n}`, name, brand: null, model_number: null, serial_number: null, retailer_name: null, purchase_date: '2025-03-12',
        purchase_price: 199, price_is_estimated: false, currency: 'EUR', quantity: 1, category: '家電', warranty_end: null,
        warranty_lifetime: false, receipts: [], photo: null,
      })),
      { lang: 'en', owner: '王小明', size: 'A4', thumbs: new Map(), receiptPages: new Map(), receiptsOmitted: 0, withReceipts: false },
    );
    const raw = pdf.toString('latin1');
    expect(raw).toContain('NotoSansSC');
    expect(raw).toContain('NotoSansKR');
  });

  it('dates in the person’s language', () => {
    expect(fmtDay('2025-03-12', 'en')).toBe('Mar 12, 2025');
    expect(fmtDay('2025-03-12', 'de')).toBe('12. März 2025');
  });

  it('categories in the report’s language; unknown ones keep their name', () => {
    expect(categoryName('appliances', 'Appliances', 'de')).toBe('Haushaltsgeräte');
    expect(categoryName('appliances', 'Appliances', 'en')).toBe('Appliances');
    expect(categoryName('new_kind', 'New kind', 'fr')).toBe('New kind');
  });

  it('totals per currency, counting quantities, never mixing currencies', () => {
    expect(totals([
      item({ purchase_price: 69, quantity: 4, currency: 'EUR' }),
      item({ purchase_price: 100.5, currency: 'EUR' }),
      item({ purchase_price: 799, currency: 'USD' }),
      item({ purchase_price: null, currency: 'EUR' }),
    ])).toEqual([{ currency: 'USD', amount: 799 }, { currency: 'EUR', amount: 376.5 }]);
  });

  it('lays out hundreds of items over pages, in every language', async () => {
    const many = Array.from({ length: 120 }, (_, k) => item({
      name: `Item ${k} with a fairly long name that wraps onto a second line in the list`, brand: 'Brand', model_number: `M${k}`,
      serial_number: `SN${k}`, purchase_date: '2024-01-01', purchase_price: 10 + k, currency: 'EUR', category: k % 3 ? 'Electronics' : null,
      warranty_end: '2030-01-01', receipts: k % 2 ? [{ id: `r${k}`, storage_path: 'x', mime: 'application/pdf' }] : [],
    }));
    for (const lang of ['en', 'fr', 'de'] as const) {
      const pdf = await renderList(many, { ...opts, lang });
      const doc = await PDFDocument.load(pdf);
      expect(doc.getPageCount()).toBeGreaterThan(5);
    }
  });

  it('an empty inventory still makes a one-page report', async () => {
    const doc = await PDFDocument.load(await renderList([], opts));
    expect(doc.getPageCount()).toBe(1);
  });
});
