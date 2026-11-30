import './setup-env.js';
import { describe, expect, it } from 'vitest';
import { parseCandidateDate } from '../../src/lib/dates.js';
import { normalizeAmount } from '../../src/services/ai/validate.js';
import * as V from '../../src/validators/index.js';

describe('European receipts', () => {
  it('reads amounts in every local format', () => {
    expect(normalizeAmount('1,249.98')).toBe('1249.98');
    expect(normalizeAmount('1.249,98 €')).toBe('1249.98');
    expect(normalizeAmount('1 249,98 €')).toBe('1249.98');
    expect(normalizeAmount('1 249,98 €')).toBe('1249.98');
    expect(normalizeAmount("CHF 1'249.95")).toBe('1249.95');
    expect(normalizeAmount('EUR 12,5')).toBe('12.5');
    expect(normalizeAmount('49.–')).toBe('49');
    expect(normalizeAmount('$1,299')).toBe('1299');
    expect(normalizeAmount('€')).toBeNull();
  });
  it('reads dates day-first in Europe', () => {
    expect(parseCandidateDate('03.04.2026', 'DE').value).toBe('2026-04-03');
    expect(parseCandidateDate('03/04/2026', 'FR').value).toBe('2026-04-03');
    expect(parseCandidateDate('03/04/2026', 'US').value).toBe('2026-03-04');
    expect(parseCandidateDate('25.12.2026', 'CH').value).toBe('2026-12-25');
  });
  it('accepts the new countries, currencies and languages', () => {
    expect(V.ProfilePatch.safeParse({ country_code: 'DE', default_currency: 'EUR', locale: 'de' }).success).toBe(true);
    expect(V.ProfilePatch.safeParse({ country_code: 'CH', default_currency: 'CHF', locale: 'fr' }).success).toBe(true);
    expect(V.ProfilePatch.safeParse({ locale: 'es' }).success).toBe(false);
  });
});
