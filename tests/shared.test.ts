import { readFileSync } from 'node:fs';
import { resolve } from 'node:path';
import { describe, expect, it } from 'vitest';
import cardsData from '../data/cards.json';
import merchantsData from '../data/merchants.json';
import type { MerchantsFile } from '../src/engine';
import { decide } from '../src/shared/decide';
import { countryFromHost, currencyFromText, isForeignLang } from '../src/shared/foreign';
import { categoryFromHints } from '../src/shared/hints';
import { exportCardsJson, importCardsJson } from '../src/shared/io';
import { parsePsl, publicSuffix, registrableDomain } from '../src/shared/psl';
import { defaultState, fixtureCardsFile, type StoredState } from '../src/shared/state';
import { ADD_CARDS_MESSAGE, ALL_CARDS_OFF_MESSAGE, blankNumberErrors, capTogglesFor, CATEGORY_OPTIONS, categoryInSentence, CURRENCY_NAMES, currencyLabel, fmtUsd, hasEnabledCards, noCardsMessage, parseNumberInput } from '../src/shared/view';

const psl = parsePsl(readFileSync(resolve(__dirname, '../data/public_suffix.dat'), 'utf8'));
const merchants = merchantsData as MerchantsFile;

describe('public suffix list', () => {
  it('finds registrable domains', () => {
    expect(registrableDomain('shop.example.co.uk', psl)).toBe('example.co.uk');
    expect(registrableDomain('www.amazon.com', psl)).toBe('amazon.com');
    expect(registrableDomain('a.b.c.example.com.au', psl)).toBe('example.com.au');
    expect(registrableDomain('travelsecure.chase.com', psl)).toBe('chase.com');
    expect(registrableDomain('someone.github.io', psl)).toBe('someone.github.io');
    expect(registrableDomain('localhost', psl)).toBe('localhost');
    expect(publicSuffix('shop.example.co.uk', psl)).toBe('co.uk');
  });
  it('handles wildcard and exception rules', () => {
    expect(registrableDomain('foo.bar.ck', psl)).toBe('foo.bar.ck'); // *.ck
    expect(registrableDomain('www.ck', psl)).toBe('www.ck'); // !www.ck
  });
});

describe('foreign check', () => {
  it('country TLDs, but not generic ones', () => {
    expect(countryFromHost('example.co.uk')).toBe('GB');
    expect(countryFromHost('shop.de')).toBe('DE');
    expect(countryFromHost('amazon.co.jp')).toBe('JP');
    expect(countryFromHost('startup.io')).toBeNull();
    expect(countryFromHost('fubo.tv')).toBeNull();
    expect(countryFromHost('amazon.com')).toBeNull();
  });
  it('html lang', () => {
    expect(isForeignLang('en-GB')).toBe(true);
    expect(isForeignLang('de')).toBe(true);
    expect(isForeignLang('en')).toBe(false);
    expect(isForeignLang('en-US')).toBe(false);
    expect(isForeignLang('es-US')).toBe(false);
    expect(isForeignLang(null)).toBe(false);
  });
  it('currency from prices', () => {
    expect(currencyFromText('Total £68.99 Delivery £4.99')).toBe('GBP');
    expect(currencyFromText('Total $42.99')).toBe('USD');
    expect(currencyFromText('Gesamt 12,99 € inkl. MwSt')).toBe('EUR');
    expect(currencyFromText('CA$ 20.00 and CA$5')).toBe('CAD');
    expect(currencyFromText('Price 1,200 JPY')).toBe('JPY');
    expect(currencyFromText('no prices here')).toBeNull();
  });
});

describe('page hints', () => {
  it('schema types win, then title words', () => {
    expect(categoryFromHints({ schemaTypes: ['Restaurant'], siteName: null, title: null })).toBe('restaurant');
    expect(categoryFromHints({ schemaTypes: ['WebPage'], siteName: null, title: 'Grand Hotel Downtown' })).toBe('hotel_direct');
    expect(categoryFromHints({ schemaTypes: ['GasStation'], siteName: null, title: null })).toBe('gas');
    expect(categoryFromHints({ schemaTypes: [], siteName: null, title: 'Lavender Candle' })).toBeNull();
  });
});

/** David's six cards (data/cards.json): what the decide tests have always used. A fresh install starts empty. */
function fixtureState(): StoredState {
  return { ...defaultState('2026-12-10'), cardsFile: fixtureCardsFile() };
}

describe('decide', () => {
  const state = fixtureState();
  it('merchant map', () => {
    const d = decide(state, merchants, psl, { url: 'https://www.amazon.com/checkout' });
    expect(d).toMatchObject({ domain: 'amazon.com', category: 'amazon', categorySource: 'merchant', needsAsk: false, foreign: false });
    expect(d.recommendation.cardId).toBe('amex-blue-cash-everyday');
  });
  it('saved choice beats the merchant map', () => {
    const s = { ...fixtureState(), siteCategories: { 'amazon.com': 'restaurant' as const } };
    const d = decide(s, merchants, psl, { url: 'https://smile.amazon.com/x' });
    expect(d.categorySource).toBe('saved');
    expect(d.recommendation.cardId).toBe('amex-gold');
  });
  it('page hints, then ask', () => {
    const hinted = decide(state, merchants, psl, {
      url: 'https://www.marios-pizzeria-test.com/order',
      hints: { schemaTypes: ['Restaurant'], siteName: null, title: null },
    });
    expect(hinted).toMatchObject({ category: 'restaurant', categorySource: 'hints', needsAsk: true });
    const unknown = decide(state, merchants, psl, { url: 'https://www.tiny-candle-shop.com/' });
    expect(unknown).toMatchObject({ category: 'general', categorySource: 'unknown', needsAsk: true });
  });
  it('GBP site is foreign and never picks FU or BCE', () => {
    const d = decide(state, merchants, psl, { url: 'https://www.example-shop.co.uk/checkout', lang: 'en-GB', priceText: 'Total £68.99' });
    expect(d.foreign).toBe(true);
    expect(d.foreignReasons.length).toBe(3);
    expect(['chase-freedom-unlimited', 'amex-blue-cash-everyday']).not.toContain(d.recommendation.cardId);
    expect(d.recommendation.warnings.map((w) => w.code)).toContain('foreign_fees');
  });
  it('per-site foreign override wins', () => {
    const s = { ...fixtureState(), siteForeign: { 'example-shop.co.uk': false } };
    expect(decide(s, merchants, psl, { url: 'https://www.example-shop.co.uk/checkout', lang: 'en-GB' }).foreign).toBe(false);
  });
  it('uses cap state and tie setting', () => {
    const s = { ...fixtureState(), capState: { 'amex-blue-cash-everyday': { us_online_retail: { reached: true } } } };
    expect(decide(s, merchants, psl, { url: 'https://www.amazon.com/' }).recommendation.cardId).toBe('chase-freedom-unlimited');
    const t = fixtureState();
    t.settings.preferCashOnTie = false;
    expect(decide(t, merchants, psl, { url: 'https://www.amazon.com/' }).recommendation.cardId).toBe('chase-freedom-unlimited');
  });
  it('cap toggles for the rules in play', () => {
    const toggles = capTogglesFor(fixtureState(), 'us_online_retail');
    expect(toggles).toEqual([
      { cardId: 'amex-blue-cash-everyday', key: 'us_online_retail', title: 'BCE US online retail', detail: '$6k a year at 3%', reached: false },
    ]);
    expect(capTogglesFor(fixtureState(), 'airline_united')).toEqual([]);
    const reached = { ...fixtureState(), capState: { 'amex-blue-cash-everyday': { us_online_retail: { reached: true } } } };
    expect(capTogglesFor(reached, 'us_online_retail')[0]!.reached).toBe(true);
    // A turned-off card's caps aren't in play.
    const off = fixtureState();
    off.cardsFile.cards.find((c) => c.id === 'amex-blue-cash-everyday')!.enabled = false;
    expect(capTogglesFor(off, 'us_online_retail')).toEqual([]);
  });
  it('a fresh install has no cards, and says so instead of "no accepted card"', () => {
    const fresh = defaultState('2026-12-10');
    expect(fresh.cardsFile.cards).toEqual([]);
    expect(hasEnabledCards(fresh.cardsFile)).toBe(false);
    expect(ADD_CARDS_MESSAGE).toBe('Add your cards to get answers.');
    expect(noCardsMessage(fresh.cardsFile)).toBe(ADD_CARDS_MESSAGE);
    expect(decide(fresh, merchants, psl, { url: 'https://www.amazon.com/' }).recommendation.cardId).toBeNull();
    const allOff = fixtureState();
    for (const c of allOff.cardsFile.cards) c.enabled = false;
    expect(hasEnabledCards(allOff.cardsFile)).toBe(false);
    expect(noCardsMessage(allOff.cardsFile)).toBe(ALL_CARDS_OFF_MESSAGE);
    expect(ALL_CARDS_OFF_MESSAGE).toBe('All your cards are turned off. Turn one on to get answers.');
  });
});

describe('import and export', () => {
  it('export then import changes nothing', () => {
    const original = fixtureState().cardsFile;
    const text = exportCardsJson(original);
    const back = importCardsJson(text);
    expect(back.ok).toBe(true);
    expect(back.value).toEqual(original);
    expect(exportCardsJson(back.value!)).toBe(text);
  });
  it('rejects broken files with readable errors', () => {
    expect(importCardsJson('{ nope').errors[0]).toMatch(/Not valid JSON/);
    expect(importCardsJson('{"version":1}').ok).toBe(false);
  });
});

describe('card editor numbers', () => {
  it('reads a blank field as NaN, not 0', () => {
    expect(parseNumberInput('')).toBeNaN();
    expect(parseNumberInput('  ')).toBeNaN();
    expect(parseNumberInput('0')).toBe(0);
    expect(parseNumberInput('2.7')).toBe(2.7);
  });
  it('refuses to save a blank fee or base rate, with the iPhone messages', () => {
    const cards = structuredClone(fixtureState().cardsFile.cards);
    expect(blankNumberErrors(cards)).toEqual([]);
    cards[2]!.foreignFeePct = parseNumberInput('');
    cards[0]!.baseRate = NaN;
    expect(blankNumberErrors(cards)).toEqual([
      'Amex Gold: enter a base rate.',
      'Chase Freedom Unlimited: enter a foreign fee, 0 if none.',
    ]);
  });
});

// The iPhone app's CoreTests.categoriesInSentence checks the same table.
const IN_SENTENCE: Record<string, string> = {
  restaurant: 'restaurants and food delivery',
  us_supermarket: 'US supermarkets',
  online_grocery: 'online grocery',
  whole_foods: 'Whole Foods Market',
  gas_ev: 'gas and EV charging',
  gas: 'gas stations',
  costco_gas: 'Costco gas stations',
  ev_charging: 'EV charging',
  streaming: 'streaming',
  drugstore: 'drugstores',
  us_online_retail: 'US online retail',
  amazon: 'Amazon',
  airline_united: 'United Airlines',
  airline_aa: 'American Airlines',
  airline_delta: 'Delta Air Lines',
  airline_southwest: 'Southwest Airlines',
  airline_alaska: 'Alaska and Hawaiian Airlines',
  airline_jetblue: 'JetBlue',
  airline_direct: 'airlines (direct)',
  hotel_marriott: 'Marriott hotels',
  hotel_hilton: 'Hilton hotels',
  hotel_hyatt: 'Hyatt hotels',
  hotel_ihg: 'IHG hotels',
  hotel_direct: 'hotels (direct)',
  chase_travel: 'Chase Travel portal',
  amex_travel_prepaid_hotel: 'Amex Travel prepaid hotels',
  aa_hotels_cars: 'AAdvantage Hotels and Cars',
  vacation_rental: 'vacation rentals',
  rideshare_transit: 'rideshare, transit and parking',
  rental_car: 'rental cars',
  wholesale_club: 'wholesale clubs',
  costco: 'Costco',
  apple: 'Apple',
  general: 'everything else',
};

describe('display text', () => {
  it('lowercases category labels mid-sentence but keeps names', () => {
    expect(Object.keys(IN_SENTENCE).sort()).toEqual(CATEGORY_OPTIONS.map((c) => c.id).sort());
    for (const { id } of CATEGORY_OPTIONS) expect(categoryInSentence(id)).toBe(IN_SENTENCE[id]);
  });

  it('names reward currencies', () => {
    // Same table as CoreTests.displayFormats in the iPhone app: the catalog's label first.
    expect(currencyLabel('cash')).toBe('Cash back');
    expect(currencyLabel('chase_ur')).toBe('Chase Ultimate Rewards points');
    expect(currencyLabel('delta_skymiles')).toBe('Delta SkyMiles');
    expect(currencyLabel('chase_ur', null)).toBe('Chase Ultimate Rewards');
    expect(currencyLabel('amex_mr', null)).toBe('Amex Membership Rewards');
    expect(currencyLabel('united_miles', null)).toBe('United miles');
    expect(currencyLabel('aa_miles', null)).toBe('American AAdvantage miles');
    expect(currencyLabel('citi_ty')).toBe('Citi ty');
  });

  it('has a name for every currency in the bundled cards', () => {
    // Same check as CoreTests.displayFormats, so a new currency can't be named in only one app.
    for (const key of Object.keys(cardsData.pointValuesCents)) expect(CURRENCY_NAMES[key], key).toBeDefined();
  });

  it('shortens round dollar caps', () => {
    expect(fmtUsd(50000)).toBe('$50k');
    expect(fmtUsd(1500)).toBe('$1,500');
    expect(fmtUsd(250)).toBe('$250');
    expect(fmtUsd(1500.5)).toBe('$1,500.5');
    expect(fmtUsd(999.9999)).toBe('$1,000');
    expect(fmtUsd(50_000_000)).toBe('$50000k');
  });
});
