// Recall alerts: reading CPSC and EU Safety Gate data, and deciding which
// items a recall may affect. Fixtures are real records from both sources.
import './setup-env.js';
import { readFileSync } from 'node:fs';
import { describe, expect, it } from 'vitest';
import {
  brandKey, fromCpsc, matchStrength, modelKey, parseSafetyGateList, parseSafetyGateReport, plainRemedy, tidySafetyGate,
  type ItemForMatch, type RecallRecord,
} from '../../src/services/recall.service.js';

const cpsc = (JSON.parse(readFileSync(new URL('../fixtures/cpsc-recalls.json', import.meta.url), 'utf8')) as unknown[])
  .map(fromCpsc).filter((r): r is RecallRecord => !!r);
const eu = parseSafetyGateReport(readFileSync(new URL('../fixtures/safety-gate-week.xml', import.meta.url), 'utf8'));
const us = (start: string) => cpsc.find((r) => r.title.startsWith(start))!;

const item = (o: Partial<ItemForMatch>): ItemForMatch => ({
  id: 'i1', user_id: 'u1', name: 'Thing', brand: null, brand_key: null, model_number: null, sku: null, purchase_date: null, ...o,
});

describe('reading the sources', () => {
  it('CPSC: the recalling company is the brand, with region, hazard, remedy and photo', () => {
    expect(cpsc).toHaveLength(5);
    const bose = us('Bose');
    expect(bose).toMatchObject({ source: 'cpsc', region: 'US', brand: 'Bose', brand_key: 'bose', product_type: 'Speakers' });
    expect(bose.published_on).toMatch(/^\d{4}-\d{2}-\d{2}$/);
    expect(bose.hazard).toBeTruthy();
    expect(bose.remedy).toBeTruthy();
    expect(bose.image_url).toMatch(/^https:/);
    expect(bose.url).toMatch(/^https:\/\/(www\.)?cpsc\.gov/);
  });

  it('CPSC: "Fidlock GmbH, of Hannover, Germany" is the company, without the place', () => {
    const f = us('Fidlock');
    expect(f.brand_key).toBe('fidlock');
    expect(f.search_keys).toContain('fidlock');
  });

  it('measurements in a notice are not model numbers ("17-digit", "12-inch")', () => {
    for (const r of cpsc) {
      for (const k of r.model_keys) expect(k).not.toMatch(/^\d+(digit|inch|pack|volt|v)$/);
    }
  });

  it('EU Safety Gate: brand, model, barcode and date from the weekly report', () => {
    expect(eu).toHaveLength(6);
    const stove = eu.find((r) => r.source_ref === 'SR/03550/26')!;
    expect(stove).toMatchObject({
      source: 'eu_safety_gate', region: 'EU', published_on: '2026-12-01', brand: 'MULTIFIRE 3', brand_key: 'multifire3',
      models: ['PIN51CO4354'], model_keys: ['pin51co4354'], barcodes: ['3856005176199'],
    });
    expect(stove.hazard).toMatch(/carbon monoxide/i);
    expect(stove.image_url).toMatch(/^https:\/\/ec\.europa\.eu/);
  });

  it('EU measures get one field per line, and run-together sentences a space', () => {
    expect(tidySafetyGate('Type of economic operator to whom the measure(s) were ordered: RetailerCategory of measure(s): Ban on the marketingDate of entry into force: Unknown'))
      .toBe('Type of economic operator to whom the measure(s) were ordered: Retailer\nCategory of measure(s): Ban on the marketing\nDate of entry into force: Unknown');
    expect(tidySafetyGate('up to 89% by weight).Lead poses a risk.')).toBe('up to 89% by weight). Lead poses a risk.');
    const stove = eu.find((r) => r.source_ref === 'SR/03550/26')!;
    expect(stove.remedy).toContain('\nCategory of measure(s):');
  });

  it('EU alerts without a brand never match on brand', () => {
    const noBrand = eu.filter((r) => !r.brand);
    expect(noBrand.length).toBeGreaterThan(0);
    for (const r of noBrand) {
      expect(r.search_keys).toEqual([]);
      expect(matchStrength(item({ name: r.product_name ?? 'x', brand: 'Unknown' }), r)).toBeNull();
    }
  });

  it('lists the weekly reports, newest first', () => {
    const list = parseSafetyGateList(`<Safety-Gate><weeklyReport><reference>Report-2026-48</reference><URL>https://x/48?a=1&amp;b=2</URL></weeklyReport>
      <weeklyReport><reference>Report-2026-47</reference><URL>https://x/47</URL></weeklyReport></Safety-Gate>`);
    expect(list).toEqual([{ reference: 'Report-2026-48', url: 'https://x/48?a=1&b=2' }, { reference: 'Report-2026-47', url: 'https://x/47' }]);
  });
});

describe('keys', () => {
  it('brands compare without case, spaces, punctuation or company forms', () => {
    expect(brandKey('Bosch GmbH')).toBe('bosch');
    expect(brandKey('BLACK+DECKER')).toBe('blackdecker');
    expect(brandKey('Black & Decker Inc.')).toBe('blackdecker');
    expect(brandKey('  ')).toBeNull();
  });
  it('models compare without spaces or dashes', () => {
    expect(modelKey('WH-1000 XM5')).toBe('wh1000xm5');
    expect(modelKey('a1')).toBeNull();
  });
});

describe('which items a recall may affect', () => {
  it('a model number on the item that the notice lists: likely', () => {
    const stove = eu.find((r) => r.brand_key === 'multifire3')!;
    expect(matchStrength(item({ name: 'Camping stove', brand: 'Multifire 3', model_number: 'PIN51-CO4354' }), stove)).toBe('model');
  });

  it('the model with a colour suffix in the notice still counts', () => {
    const r = { ...us('Bose'), model_keys: ['wh1000xm5b'] };
    expect(matchStrength(item({ name: 'Headphones', brand: 'Bose', model_number: 'WH-1000XM5' }), r)).toBe('model');
  });

  it('the barcode on the item (SKU) matches even without a brand', () => {
    const stove = eu.find((r) => r.brand_key === 'multifire3')!;
    expect(matchStrength(item({ name: 'Stove', sku: '3856005176199' }), stove)).toBe('model');
  });

  it('brand and the same kind of product, no model: possible', () => {
    expect(matchStrength(item({ name: 'Bose S1 Pro speaker', brand: 'Bose' }), us('Bose'))).toBe('name');
    expect(matchStrength(item({ name: 'Infinity fire pit', brand: 'Sharper Image' }), us('Allstar'))).toBe('name');
    expect(matchStrength(item({ name: 'Digital air fryer oven', brand: 'Gourmia' }), us('Gourmia'))).toBe('name');
  });

  it('a brand at the start of a product line ("Anker" in "AnkerWork")', () => {
    expect(matchStrength(item({ name: 'Conference speaker', brand: 'Anker' }), us('Fantasia'))).toBe('name');
  });

  it('same brand, different kind of product: no match', () => {
    expect(matchStrength(item({ name: 'QuietComfort headphones', brand: 'Bose' }), us('Bose'))).toBeNull();
  });

  it('words like "baby" or "portable" alone don’t make it the same product', () => {
    const toy = { ...us('Bose'), brand_key: 'fisherprice', search_keys: ['fisher', 'price', 'fisherprice', 'dumbbell', 'toy', 'baby', 'biceps'],
      title: 'Fisher-Price Recalls Dumbbell Toy in Baby Biceps Gift Sets', product_name: 'Baby Biceps Gift Set', product_type: 'Toys' };
    expect(matchStrength(item({ name: 'Baby rocker', brand: 'Fisher-Price' }), toy)).toBeNull();
    expect(matchStrength(item({ name: 'Dumbbell toy', brand: 'Fisher-Price' }), toy)).toBe('name');
  });

  it('a different brand: no match, even for the same kind of product', () => {
    expect(matchStrength(item({ name: 'Bluetooth speaker', brand: 'Sony' }), us('Bose'))).toBeNull();
  });

  it('no brand on the item: no match on words alone', () => {
    expect(matchStrength(item({ name: 'Bose speaker' }), us('Bose'))).toBeNull();
  });

  it('a different model number does not make it likely', () => {
    const stove = eu.find((r) => r.brand_key === 'multifire3')!;
    expect(matchStrength(item({ name: 'Stove', brand: 'Multifire 3', model_number: 'XYZ9999' }), stove)).toBe('name');
  });

  it('a brand-only notice from more than two years before the purchase is left out', () => {
    const old = { ...us('Bose'), published_on: '2022-01-10' };
    expect(matchStrength(item({ name: 'Bose speaker', brand: 'Bose', purchase_date: '2026-06-01' }), old)).toBeNull();
    expect(matchStrength(item({ name: 'Bose speaker', brand: 'Bose', purchase_date: '2023-06-01' }), old)).toBe('name');
  });

  it('short brands only match whole words ("LG" is not in "LGBT…")', () => {
    const r = { ...us('Bose'), brand_key: 'x', search_keys: ['lgbtq', 'speaker'] };
    expect(matchStrength(item({ name: 'Speaker', brand: 'LG' }), r)).toBeNull();
  });
});

describe('what to do, in plain words', () => {
  // FACOM screwdriver, EU Safety Gate, 1 Dec 2026: three measures by two operators.
  const facom = [
    'Type of economic operator taking notified measure(s): Manufacturer', 'Category of measure(s): Recall of the product from end users',
    'Date of entry into force: 22/10/2026', 'Type of economic operator taking notified measure(s): Manufacturer',
    'Category of measure(s): Withdrawal of the product from the market', 'Date of entry into force: Unknown',
    'Type of economic operator taking notified measure(s): Other', 'Category of measure(s): Removal of this product listing by the online marketplace',
    'Date of entry into force: 30/11/2026',
  ].join('\n');

  it('EU measures become one line each, the recall first', () => {
    expect(plainRemedy('eu_safety_gate', facom)).toBe([
      'Recall: stop using it, and contact the seller or manufacturer about a refund, repair or replacement.',
      'Taken off sale.',
      'Removed from online marketplaces.',
    ].join('\n'));
  });

  it('without a recall, says to check the notice; repeats and "not yet taken" drop out', () => {
    const banned = 'Category of measure(s): Ban on the marketing of the product and any accompanying measures\n'
      + 'Category of measure(s): Ban on the marketing of the product and any accompanying measures\nCategory of measure(s): Measure not yet taken.';
    expect(plainRemedy('eu_safety_gate', banned)).toBe('Banned from sale.\nIf you have one, check the official notice before you use it again.');
  });

  it('US remedies and already plain text stay as they are', () => {
    expect(plainRemedy('cpsc', 'Refund')).toBe('Refund');
    expect(plainRemedy('eu_safety_gate', 'Contact the seller.')).toBe('Contact the seller.');
    expect(plainRemedy('eu_safety_gate', null)).toBeNull();
  });
});
