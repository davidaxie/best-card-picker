// The words the catalog screens show (PRD 6.2, 6.3, 9.1). Parity tests check the
// iPhone says the same; these check what is said.
import { describe, expect, it } from 'vitest';
import {
  addTarget,
  aliasMatch,
  capSwitches,
  factsLine,
  feeText,
  instantiate,
  perkText,
  siteName,
  sourceText,
  statusText,
  unconfirmedText,
  type CatalogEntry,
  type CatalogFile,
} from '../src/engine';
import { BUNDLED_CATALOG } from '../src/shared/catalog';
import { capSwitchText, centsText, listText, pickText } from '../src/shared/view';

const catalog = BUNDLED_CATALOG;
const entry = (id: string) => catalog.cards.find((e) => e.catalogId === id)!;

describe('facts, fee and status', () => {
  it('names the issuer once when the network has the same name', () => {
    const gold = entry('amex-gold');
    expect(factsLine(gold.card, gold, '2026-12-10')).toBe('American Express · $325 a year · No foreign fee');
    const dc = entry('citi-double-cash');
    expect(factsLine(dc.card, dc, '2026-12-10')).toBe('Citi · Mastercard · No annual fee · 3% foreign fee');
    expect(factsLine({ network: 'visa', foreignFeePct: 0 }, undefined, '2026-12-10')).toBe('Custom card · Visa · No foreign fee');
  });

  it('shows an announced fee change only until it takes effect', () => {
    const aa = entry('citi-aa-platinum');
    expect(factsLine(aa.card, aa, '2027-01-23')).toBe('Citi · Mastercard · $99 a year ($150 from Jan 24, 2027) · No foreign fee');
    expect(factsLine(aa.card, aa, '2027-01-24')).toBe('Citi · Mastercard · $99 a year · No foreign fee');
    expect(feeText(entry('citi-double-cash'))).toBe('No annual fee');
  });

  it('labels cards closed to new applicants and discontinued cards', () => {
    expect(statusText(entry('amex-gold'), catalog)).toBeNull();
    expect(statusText(entry('amex-green'), catalog)).toBe('No longer offered to new applicants');
    const old: CatalogEntry = { ...structuredClone(entry('amex-green')), catalogId: 'old', status: 'discontinued', replacedBy: 'amex-gold', replacedOn: '2026-07-01' };
    const withOld: CatalogFile = { ...catalog, cards: [...catalog.cards, old] };
    expect(statusText(old, withOld)).toBe('Became American Express Gold Card on Jul 1, 2026');
    expect(addTarget(old, withOld).catalogId).toBe('amex-gold');
    const gone = { ...old, replacedBy: undefined };
    expect(statusText(gone, withOld)).toBe('Discontinued on Jul 1, 2026');
    expect(addTarget(gone, withOld)).toBe(gone);
    expect(addTarget(entry('amex-green'), catalog).catalogId).toBe('amex-green'); // closed, not replaced
  });

  it('lists unconfirmed fields in words', () => {
    expect(unconfirmedText(entry('capital-one-venture').verify)).toBe('Not confirmed with the issuer: network.');
    expect(unconfirmedText(['foreignFeePct', 'network'])).toBe('Not confirmed with the issuer: foreign fee, network.');
    expect(unconfirmedText(undefined)).toBeNull();
    expect(unconfirmedText([])).toBeNull();
  });
});

describe('sources', () => {
  it('names the site and the check date', () => {
    expect(siteName('https://www.citi.com/credit-cards/x')).toBe('citi.com');
    expect(siteName('https://americanexpress.com')).toBe('americanexpress.com');
    expect(siteName('not a url')).toBe('not a url');
    expect(sourceText(entry('citi-aa-platinum'))).toBe('Rules from citi.com, checked Dec 10, 2026. Card terms change; your card agreement wins.');
    expect(sourceText(entry('capital-one-venture'))).toBe(
      'Rules from capitalone.com and other sources, checked Dec 10, 2026. Card terms change; your card agreement wins.',
    );
  });
});

describe('search and perks', () => {
  it('explains an alias match only when the name and issuer do not match', () => {
    const aa = entry('citi-aa-platinum');
    expect(aliasMatch(aa, 'aviator')).toBe('Aviator Red');
    expect(aliasMatch(aa, 'citi')).toBeNull();
    expect(aliasMatch(aa, '   ')).toBeNull();
    expect(aliasMatch(entry('amex-gold'), 'gold card')).toBeNull(); // "gold" and "card" are in the name and issuer words
  });

  it('says why a card ranks first', () => {
    const csp = entry('chase-sapphire-preferred');
    expect(perkText(csp.card.preferredFor![0]!)).toBe('Ranks first through Chase Travel: uses the $100 Chase Travel hotel credit');
  });
});

describe('cap switches and picks', () => {
  it('starts a cap title with a capital when the card name is not in front', () => {
    const gold = { id: 'amex-gold', ...instantiate(entry('amex-gold')) };
    const [restaurants] = capSwitches(gold);
    expect(capSwitchText(gold, restaurants!, false).title).toBe('Restaurants and food delivery');
    expect(capSwitchText(gold, restaurants!, true).title).toBe('GOLD restaurants and food delivery') // the badge code;
    expect(capSwitchText(gold, restaurants!, false).detail).toBe('$50k a year at 4x');
  });

  it('a shared cap reads as one list', () => {
    const bofa = { id: 'bofa', ...instantiate(entry('bofa-customized-cash')) };
    const [shared] = capSwitches(bofa);
    const text = capSwitchText(bofa, shared!, false);
    expect(text.title).toBe('US supermarkets, wholesale clubs, and gas and EV charging');
    expect(text.detail).toBe('$2,500 a quarter at 3% and 2%, shared');
  });

  it('lists, picks and cents', () => {
    expect(listText([])).toBe('');
    expect(listText(['a'])).toBe('a');
    expect(listText(['a', 'b'])).toBe('a and b');
    expect(listText(['a', 'b', 'c'])).toBe('a, b, and c');
    expect(pickText([], false, false, false)).toBe('It would be your pick for everything until you add more cards.');
    expect(centsText(0.25)).toBe('0.3');
    expect(centsText(1.05)).toBe('1.1');
    expect(centsText(2)).toBe('2.0');
  });
});
