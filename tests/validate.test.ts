import { describe, expect, it } from 'vitest';
import Ajv2020 from 'ajv/dist/2020';
import cards from '../data/cards.json';
import merchants from '../data/merchants.json';
import categories from '../data/categories.json';
import cardsSchema from '../data/cards.schema.json';
import merchantsSchema from '../data/merchants.schema.json';
import { CATEGORIES, validateCardsFile, validateMerchantsFile } from '../src/engine';
import type { CardsFile } from '../src/engine';
import { looksLikeCardNumber, redactCardNumbers } from '../src/engine/validate';

const clone = <T>(x: T): T => JSON.parse(JSON.stringify(x));

describe('bundled data', () => {
  it('cards.json passes the runtime validator', () => {
    const r = validateCardsFile(cards);
    expect(r.errors).toEqual([]);
    expect(r.ok).toBe(true);
  });
  it('merchants.json passes the runtime validator', () => {
    const r = validateMerchantsFile(merchants);
    expect(r.errors).toEqual([]);
  });
  it('both files pass the JSON Schema', () => {
    const ajv = new Ajv2020({ allErrors: true });
    ajv.addSchema(cardsSchema);
    const vc = ajv.compile(cardsSchema);
    const vm = ajv.compile(merchantsSchema);
    expect(vc(cards), JSON.stringify(vc.errors)).toBe(true);
    expect(vm(merchants), JSON.stringify(vm.errors)).toBe(true);
  });
  it('has the six seed cards', () => {
    expect(cards.cards.map((c) => c.id)).toEqual([
      'amex-gold', 'chase-sapphire-preferred', 'chase-freedom-unlimited', 'united-explorer', 'citi-aa-platinum', 'amex-blue-cash-everyday',
    ]);
  });
  // The card-level PRD verify marks (Gold 3x airline_direct, AA 0% foreign fee) were
  // cleared on 2026-12-03 after checking the issuer pages; see SCHEMA_CHANGES.md.
  it('keeps the PRD merchant verify flags', () => {
    const m = merchants.merchants;
    for (const match of ['safeway.com', 'cvs.com', 'walgreens.com', 'amextravel.com']) expect(m.find((x) => x.match === match)?.verify).toBe(true);
  });
  it('Blue Cash Everyday matches its Card Member Agreement (as of 2026-09-30)', () => {
    const bce = (cards as CardsFile).cards.find((c) => c.id === 'amex-blue-cash-everyday')!;
    expect(bce.currency).toBe('cash');
    expect((cards as CardsFile).pointValuesCents.cash).toBe(1); // reward dollars redeem at $1 each
    expect(bce.foreignFeePct).toBe(2.7);
    expect(bce.baseRate).toBe(1);
    expect(bce.rules.map((r) => [r.category, r.rate, r.capUsdPerYear, r.usOnly])).toEqual([
      ['us_supermarket', 3, 6000, true],
      ['us_online_retail', 3, 6000, true],
      ['gas', 3, 6000, true],
    ]);
    // The agreement's gas category is gasoline at U.S. gas stations; the note names what earns 1%.
    expect(bce.rules.find((r) => r.category === 'gas')?.note).toContain('EV charging');
  });
  it('merchant map is about 200 sites and covers the PRD starter map', () => {
    const domains = merchants.merchants.filter((m) => m.match.includes('.'));
    expect(domains.length).toBeGreaterThanOrEqual(200);
    const want: Record<string, string> = {
      'amazon.com': 'amazon', 'walmart.com': 'us_online_retail', 'target.com': 'us_online_retail',
      'doordash.com': 'restaurant', 'ubereats.com': 'restaurant', 'grubhub.com': 'restaurant', 'instacart.com': 'online_grocery',
      'safeway.com': 'us_supermarket', 'aa.com': 'airline_aa', 'delta.com': 'airline_delta', 'alaskaair.com': 'airline_alaska',
      'jetblue.com': 'airline_jetblue', 'marriott.com': 'hotel_marriott', 'hilton.com': 'hotel_hilton', 'hyatt.com': 'hotel_hyatt',
      'airbnb.com': 'vacation_rental', 'vrbo.com': 'vacation_rental', 'amextravel.com': 'amex_travel_prepaid_hotel',
      'netflix.com': 'streaming', 'spotify.com': 'streaming', 'hulu.com': 'streaming', 'cvs.com': 'drugstore',
      'walgreens.com': 'drugstore', 'uber.com': 'rideshare_transit', 'lyft.com': 'rideshare_transit', 'hertz.com': 'rental_car',
      'enterprise.com': 'rental_car', 'united.com': 'airline_united', 'costco.com': 'costco',
    };
    for (const [d, cat] of Object.entries(want)) expect(merchants.merchants.find((m) => m.match === d)?.category, d).toBe(cat);
  });
  it('every bundled merchant is in merchants.json: the fixture cards.json carries none', () => {
    expect('merchants' in cards).toBe(false);
    const byMatch = new Map(merchants.merchants.map((m) => [m.match, m]));
    expect(byMatch.get('costco')).toMatchObject({ category: 'costco', inStoreNetworks: ['visa'] });
    expect(byMatch.get('costco gasoline')).toMatchObject({ category: 'costco_gas', inStoreNetworks: ['visa'] });
    expect(byMatch.get('costco.com')).toMatchObject({ category: 'costco', onlineNetworks: ['visa', 'mastercard'] });
  });
  it('categories.json lists exactly the canonical categories', () => {
    expect(categories.categories.map((c) => c.id)).toEqual([...CATEGORIES]);
  });
});

describe('validator rejects bad input', () => {
  it('unknown category', () => {
    const c = clone(cards);
    (c.cards[0]!.rules[0] as { category: string }).category = 'groceries';
    expect(validateCardsFile(c).ok).toBe(false);
  });
  it('duplicate ids and missing point values', () => {
    const c = clone(cards);
    c.cards[1]!.id = 'amex-gold';
    c.cards[2]!.currency = 'mystery_points';
    const r = validateCardsFile(c);
    expect(r.errors.some((e) => e.includes('duplicate'))).toBe(true);
    expect(r.errors.some((e) => e.includes('mystery_points'))).toBe(true);
  });
  it('anything that looks like a card number', () => {
    const c = clone(cards) as unknown as { cards: Record<string, unknown>[] };
    c.cards[0]!.note = `my card ${Array(4).fill('0000').join(' ')}`; // built at runtime: card-shaped, not a real number
    expect(validateCardsFile(c).ok).toBe(false);
  });
  it('a card number however it is spaced, 12 digits or more, the same as the iPhone', () => {
    const groups = ['4000', '0000', '0000']; // built at runtime: card-shaped, not a real number
    const shaped = [groups.join(''), groups.join('  '), groups.join('--'), groups.join(' - '), `${groups.join(' ')} 0002`];
    for (const text of shaped) {
      expect(looksLikeCardNumber(`note ${text}`), text).toBe(true);
      expect(redactCardNumbers(`a ${text} b`), text).toBe('a [card number removed] b');
    }
    for (const text of ['2026-12-10', '1-800-432-1000', 'ends 1234 - 56, 2026-12-10', '$50,000 a year', '12345678901']) {
      expect(looksLikeCardNumber(text), text).toBe(false);
      expect(redactCardNumbers(text)).toBe(text);
    }
  });
  it('date ranges in a note are dates, not a card number; a card number beside a date still is', () => {
    const c = clone(cards) as unknown as { cards: Record<string, unknown>[] };
    c.cards[0]!.note = 'Bonus from 2026-10-01 - 2026-12-31, then 2027-01-01-2027-03-31';
    expect(validateCardsFile(c).errors).toEqual([]);
    const number = ['4000', '0000', '0000', '0002'].join(' '); // built at runtime: card-shaped, not a real number
    expect(redactCardNumbers(`2026-10-01 ${number} 2026-12-31`)).toBe('2026-10-01 [card number removed] 2026-12-31');
    // Not real dates, or touching other digits: still counted as digits.
    for (const text of ['2026-13-01 - 2026-14-31', '2026-10-32 - 2026-12-32', '12026-10-01 - 12026-12-31', '2026-10-011 - 2026-12-311']) {
      expect(looksLikeCardNumber(text), text).toBe(true);
    }
  });
  it('a field name that looks like a card number, without repeating it in the message', () => {
    const key = Array(4).fill('0000').join('-'); // built at runtime: card-shaped, not a real number
    const c = clone(cards) as unknown as { pointValuesCents: Record<string, number> };
    c.pointValuesCents[key] = 1;
    const r = validateCardsFile(c);
    expect(r.ok).toBe(false);
    expect(r.errors.some((e) => e.includes('field name looks like a card number'))).toBe(true);
    expect(r.errors.join('\n')).not.toContain(key);
  });
  it('card number, CVV or expiry fields', () => {
    for (const key of ['number', 'cvv', 'expiry', 'billingAddress']) {
      const c = clone(cards) as unknown as { cards: Record<string, unknown>[] };
      c.cards[0]![key] = 'x';
      expect(validateCardsFile(c).ok, key).toBe(false);
    }
  });
  it('last4 must be 4 or 5 digits', () => {
    const c = clone(cards) as unknown as { cards: Record<string, unknown>[] };
    c.cards[0]!.last4 = '1234';
    expect(validateCardsFile(c).ok).toBe(true);
    c.cards[0]!.last4 = '12345';
    expect(validateCardsFile(c).ok).toBe(true);
    // Look-alikes the iPhone validator used to accept: full-width digits and digits carrying an invisible mark.
    for (const bad of ['123', '123456', '12a4', 1234, '１２３４', '1234\u0301', '1234\uFE0F', '1\u20E3234']) {
      c.cards[0]!.last4 = bad;
      expect(validateCardsFile(c).ok, String(bad)).toBe(false);
    }
  });
  it('non-object input', () => {
    expect(validateCardsFile('nope').ok).toBe(false);
    expect(validateCardsFile(null).ok).toBe(false);
    expect(validateMerchantsFile([]).ok).toBe(false);
  });
});
