import { describe, expect, it } from 'vitest';
import cards from '../data/cards.json';
import merchants from '../data/merchants.json';
import categoriesData from '../data/categories.json';
import { recommend, resolveMerchant, round4, toHost, normalizeName } from '../src/engine';
import type { CardsFile, Category, Merchant, MerchantsFile } from '../src/engine';

const C = cards as CardsFile;
const M = merchants as MerchantsFile;
const lists: Merchant[][] = [C.merchants ?? [], M.merchants];

describe('round4', () => {
  it('rounds half away from zero and never returns -0', () => {
    expect(round4(3 * 1.2)).toBe(3.6);
    expect(round4(1.00005)).toBe(1.0001);
    expect(round4(-1.00005)).toBe(-1.0001);
    expect(Object.is(round4(-0.00001), 0)).toBe(true);
  });
});

describe('merchant resolution', () => {
  it('extracts hosts from URLs', () => {
    expect(toHost('https://www.Amazon.com:443/gp/cart?x=1')).toBe('www.amazon.com');
    expect(toHost("Trader Joe's")).toBeNull();
  });
  it('normalizes names', () => {
    expect(normalizeName("Trader Joe’s #123")).toBe('trader joes 123');
    expect(normalizeName('Stop & Shop')).toBe('stop shop');
  });
  it('walks subdomains down to the registrable domain', () => {
    expect(resolveMerchant('www.doordash.com', lists)?.category).toBe('restaurant');
    expect(resolveMerchant('https://checkout.netflix.com/pay', lists)?.category).toBe('streaming');
    expect(resolveMerchant('travelsecure.chase.com', lists)?.category).toBe('chase_travel');
    expect(resolveMerchant('chase.com', lists)).toBeNull();
  });
  it('matches brands by prefix and prefers the longest brand', () => {
    expect(resolveMerchant('Costco Wholesale #481', lists)?.category).toBe('costco');
    expect(resolveMerchant('Costco Gasoline', lists)?.category).toBe('costco_gas');
    expect(resolveMerchant('The Shell Seafood Shack', lists)).toBeNull();
    expect(resolveMerchant('Shell', lists)?.category).toBe('gas');
  });
  it('cards.json merchants win over merchants.json', () => {
    const override: Merchant[] = [{ match: 'amazon.com', category: 'general' }];
    expect(resolveMerchant('amazon.com', [override, M.merchants])?.category).toBe('general');
  });
});

describe('recommend', () => {
  it('produces the PRD reason line', () => {
    const r = recommend(C, M, { category: 'restaurant', channel: 'in_store' });
    expect(r.reason).toBe('4x at restaurants, about 8 cents per dollar');
  });
  it('explains perks and foreign fees in the reason', () => {
    expect(recommend(C, M, { merchant: 'united.com', channel: 'online' }).reason).toMatch(/^Perk pick: free first checked bag/);
    const fu = recommend(C, M, { category: 'drugstore', channel: 'in_store', currency: 'EUR' });
    expect(fu.ranked.find((s) => s.cardId === 'chase-freedom-unlimited')?.centsPerDollar).toBe(3);
  });
  it('ranks every accepted card', () => {
    const r = recommend(C, M, { category: 'general', channel: 'online' });
    expect(r.ranked).toHaveLength(6);
    const costco = recommend(C, M, { merchant: 'Costco', channel: 'in_store' });
    expect(costco.ranked.map((s) => s.cardId).sort()).toEqual(['chase-freedom-unlimited', 'chase-sapphire-preferred', 'united-explorer']);
  });
  it('respects enabled:false on a card', () => {
    const c = JSON.parse(JSON.stringify(C)) as CardsFile;
    c.cards[0]!.enabled = false;
    expect(recommend(c, M, { category: 'restaurant', channel: 'online' }).cardId).toBe('chase-sapphire-preferred');
  });
  it('never recommends a foreign-fee card on a GBP site, in any category (PRD acceptance)', () => {
    for (const category of categoriesData.categories.map((c) => c.id as Category)) {
      const r = recommend(C, M, { category, channel: 'online', currency: 'GBP' });
      expect(['chase-freedom-unlimited', 'amex-blue-cash-everyday'], category).not.toContain(r.cardId);
      expect(r.warnings.map((w) => w.code)).toContain('foreign_fees');
    }
  });
  it('foreign drugstore: FU nets 3.0 after its 3% fee but ranks after the no-fee cards', () => {
    // 3x UR (6.0) - 3 = 3.0 beats 2.0 on cents, but abroad fee cards rank last (spec Ranking step 0).
    const r = recommend(C, M, { category: 'drugstore', channel: 'online', currency: 'GBP' });
    expect(r.cardId).toBe('chase-sapphire-preferred');
    expect(r.centsPerDollar).toBe(2);
    expect(r.runnerUp?.cardId).toBe('amex-gold');
    const fu = r.ranked.find((s) => s.cardId === 'chase-freedom-unlimited');
    expect(fu?.centsPerDollar).toBe(3); // the fee is still subtracted, not hidden
    expect(r.ranked.slice(-2).map((s) => s.cardId)).toEqual(['chase-freedom-unlimited', 'amex-blue-cash-everyday']);
    expect(r.warnings.find((w) => w.code === 'foreign_fees')?.message).toContain('avoid Chase Freedom Unlimited');
  });
  it('abroad with only fee cards accepted: the fee card wins and the warning names it instead of saying avoid', () => {
    const r = recommend(
      C,
      M,
      { category: 'drugstore', channel: 'in_store', foreign: true },
      { disabledCards: ['amex-gold', 'chase-sapphire-preferred', 'united-explorer', 'citi-aa-platinum'] },
    );
    expect(r.cardId).toBe('chase-freedom-unlimited');
    expect(r.centsPerDollar).toBe(3);
    expect(r.reason).toContain('after the 3% foreign fee');
    // The no-fee cards are turned off here, not refused by the store, so the
    // message says "can be used", which covers both (EngineTests.swift: same text).
    expect(r.warnings.find((w) => w.code === 'foreign_fees')?.message).toBe(
      'Foreign purchase: none of your no-fee cards can be used here, so Chase Freedom Unlimited adds its 3% fee.',
    );
  });
  it("fee tier before perk: abroad, a perk card with a fee ranks after every no-fee card (David's rule, 2026-12-03)", () => {
    // No bundled perk card has a fee, so give the AA card one. ENGINE_SPEC.md Ranking step 0.
    const f = structuredClone(C);
    f.cards.find((c) => c.id === 'citi-aa-platinum')!.foreignFeePct = 3;
    const abroad = recommend(f, M, { merchant: 'aa.com', channel: 'online', currency: 'GBP' });
    expect(abroad.cardId).toBe('amex-gold');
    expect(abroad.basis).toBe('bonus');
    const aa = abroad.ranked.find((s) => s.cardId === 'citi-aa-platinum')!;
    expect(aa.basis).toBe('perk');
    expect(aa.centsPerDollar).toBe(-0.1); // 2x * 1.45 - 3
    expect(abroad.ranked.findIndex((s) => s.cardId === 'citi-aa-platinum')).toBe(3); // after Gold, Sapphire Preferred and United, first of the fee cards
    // At home the perk still wins.
    expect(recommend(f, M, { merchant: 'aa.com', channel: 'online' }).cardId).toBe('citi-aa-platinum');
  });
  it("no fee first (David's rule, 2026-12-03): abroad a fee card ranks after every no-fee card even when it earns far more after its fee", () => {
    const r = recommend(
      C,
      M,
      { category: 'chase_travel', channel: 'online', foreign: true },
      { disabledCards: ['amex-gold', 'chase-sapphire-preferred'] },
    );
    expect(r.cardId).toBe('citi-aa-platinum');
    expect(r.centsPerDollar).toBe(1.45);
    expect(r.runnerUp).toEqual({ cardId: 'united-explorer', centsPerDollar: 1.2 });
    const fu = r.ranked.find((s) => s.cardId === 'chase-freedom-unlimited')!;
    expect(fu.centsPerDollar).toBe(7); // 5x UR * 2.0 - 3% fee: more than either no-fee card
    expect(r.ranked.map((s) => s.cardId)).toEqual(['citi-aa-platinum', 'united-explorer', 'chase-freedom-unlimited', 'amex-blue-cash-everyday']);
  });
  it('fee ordering applies only abroad: a US drugstore still picks FU', () => {
    const r = recommend(C, M, { category: 'drugstore', channel: 'in_store' });
    expect(r.cardId).toBe('chase-freedom-unlimited');
    expect(r.centsPerDollar).toBe(6);
  });
  it('gas and EV charging are separate purchases: Blue Cash Everyday earns 3% on gas only', () => {
    // Sapphire Preferred's gas_ev rule covers both children by parent fallback.
    for (const category of ['gas', 'ev_charging'] as const) {
      const r = recommend(C, M, { category, channel: 'in_store' });
      expect(r.cardId).toBe('chase-sapphire-preferred');
      expect(r.centsPerDollar).toBe(6);
    }
    const off = { disabledCards: ['chase-sapphire-preferred'] };
    const gas = recommend(C, M, { category: 'gas', channel: 'in_store' }, off);
    // 3% cash ties Freedom Unlimited's 1.5x UR at 3.0 cents and the tie goes to cash.
    expect(gas.cardId).toBe('amex-blue-cash-everyday');
    expect(gas.centsPerDollar).toBe(3);
    expect(gas.runnerUp?.cardId).toBe('chase-freedom-unlimited');
    const ev = recommend(C, M, { category: 'ev_charging', channel: 'in_store', date: '2027-01-23' }, off);
    expect(ev.cardId).toBe('chase-freedom-unlimited');
    expect(ev.runnerUp).toEqual({ cardId: 'amex-gold', centsPerDollar: 2 });
    // The AA card adds 2x on EV charging on 2027-01-24 (2.9 cents), still behind Freedom Unlimited.
    const evLater = recommend(C, M, { category: 'ev_charging', channel: 'in_store', date: '2027-01-24' }, off);
    expect(evLater.cardId).toBe('chase-freedom-unlimited');
    expect(evLater.runnerUp).toEqual({ cardId: 'citi-aa-platinum', centsPerDollar: 2.9 });
  });
  it('is pure: does not mutate its inputs', () => {
    const before = JSON.stringify(C);
    recommend(C, M, { merchant: 'amazon.com', channel: 'online' }, { capState: { 'amex-blue-cash-everyday': { us_online_retail: { reached: true } } } });
    expect(JSON.stringify(C)).toBe(before);
  });
});

// The bundled data marks verify only the AA card's two partial-coverage rules from 2027-01-24,
// so these tests add the flags under test to a copy. EngineTests.swift checks the same messages.
describe('verify warnings', () => {
  const flagged = (): CardsFile => {
    const f = structuredClone(C);
    const gold = f.cards.find((c) => c.id === 'amex-gold')!;
    gold.rules.find((r) => r.category === 'airline_direct')!.verify = true;
    f.cards.find((c) => c.id === 'citi-aa-platinum')!.verify = ['foreignFeePct'];
    return f;
  };
  it('the bundled cards flag only the AA card\'s partial-coverage rules from 2027-01-24', () => {
    const flags = C.cards.flatMap((c) => [...(c.verify ?? []).map((f) => `${c.id}.${f}`), ...c.rules.filter((r) => r.verify).map((r) => `${c.id}:${r.category}`)]);
    expect(flags).toEqual(['citi-aa-platinum:streaming', 'citi-aa-platinum:rideshare_transit']);
  });
  it('warns when the rule that sets the rate is marked verify, including the airline_direct fallback', () => {
    const r = recommend(flagged(), M, { merchant: 'delta.com', channel: 'online' });
    expect(r.cardId).toBe('amex-gold');
    expect(r.warnings).toEqual([
      { code: 'verify_rule', message: "Amex Gold 3x on flights booked with the airline is marked verify. Check the issuer's terms." },
    ]);
    const fallback = recommend(flagged(), M, { merchant: 'united.com', channel: 'online' }, { disabledCards: ['united-explorer'] });
    expect(fallback.warnings.map((w) => w.message)).toEqual([
      "Amex Gold 3x on flights booked with the airline is marked verify. Check the issuer's terms.",
    ]);
  });
  it("warns about a card's verify-flagged foreign fee only abroad", () => {
    const abroad = recommend(flagged(), M, { merchant: 'aa.com', channel: 'online', currency: 'GBP' });
    expect(abroad.cardId).toBe('citi-aa-platinum');
    expect(abroad.warnings.find((w) => w.code === 'verify_card')?.message).toBe(
      "Citi AAdvantage Platinum Select's 0% foreign fee is marked verify.",
    );
    const home = recommend(flagged(), M, { merchant: 'aa.com', channel: 'online' });
    expect(home.warnings.map((w) => w.code)).not.toContain('verify_card');
  });
});
