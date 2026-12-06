// Home inventory report: the PDF text, money and totals, and the list layout.
import './setup-env.js';
import { PDFDocument } from 'pdf-lib';
import { describe, expect, it } from 'vitest';
import { robotoText } from '../../src/lib/pdf-fonts.js';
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

  it('PDF text: Roboto draws Latin, Greek and Cyrillic; other scripts become "?"', () => {
    expect(robotoText('€ Żółć Привет Ελλάδα')).toBe('€ Żółć Привет Ελλάδα');
    expect(robotoText('東京')).toBe('??');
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
