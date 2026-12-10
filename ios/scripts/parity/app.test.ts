// Dumps the text and card faces both front ends show (src/shared/art.ts,
// src/shared/view.ts and the card-facts helpers in src/engine/catalog.ts), with
// the inputs that produced them, so the Swift tests (AppParityTests.swift)
// check that the iPhone app shows the same words and colours.
// Run: ios/scripts/ts-parity.sh
import { writeFileSync } from 'node:fs';
import { expect, test } from 'vitest';
import cardsJson from '../../../data/cards.json';
import catalogJson from '../../../data/catalog.json';
import fixtureJson from '../../../tests/fixtures/catalog-fixture.json';
import {
  addFromCatalog,
  addTarget,
  aliasMatch,
  capSwitches,
  choiceCombinations,
  CATEGORIES,
  factsLine,
  feeText,
  instantiate,
  perkText,
  siteName,
  sourceText,
  statusText,
  unconfirmedText,
  type Card,
  type CardsFile,
  type CatalogFile,
  type Category,
  type Network,
} from '../../../src/engine';
import { cardArt, entryArt } from '../../../src/shared/art';
import { capSwitchText, centsText, currencyLabel, listText, pickText } from '../../../src/shared/view';

const OUT = 'ios/Packages/BestCardEngine/Tests/CardPickerCoreTests/Resources/ts_app.json';
/** Before and after Citi AA's fee change, and a day in 2027's first quarter. */
const DATES = ['2026-12-10', '2027-01-24', '2027-02-15'] as const;

const catalogs = { real: catalogJson as unknown as CatalogFile, fixture: fixtureJson as unknown as CatalogFile } as const;
type CatalogName = keyof typeof catalogs;
const wallet = cardsJson as unknown as CardsFile;
/** Searches whose matching alias the list shows ("Matches “Aviator”"). */
const ALIAS_QUERIES = ['', 'aviator', 'AVIATOR red', 'csp', 'amex plat', 'plat', 'sapphire', 'prime', 'boa', 'bofa custom', 'chase', 'zzz', 'café'];

/** Every catalog entry: its facts, source line and face, before and after adding (under a nickname). */
function entryCases() {
  return (Object.keys(catalogs) as CatalogName[]).flatMap((name) => {
    const catalog = catalogs[name];
    return catalog.cards.map((entry) => {
      const { card } = addFromCatalog({ ...wallet, cards: [] }, catalog, entry);
      const nicknamed: Card = { ...card, name: `${card.name} (mine)` };
      return {
        catalog: name,
        catalogId: entry.catalogId,
        card: nicknamed,
        fee: feeText(entry),
        status: statusText(entry, catalog),
        facts: DATES.map((d) => factsLine(nicknamed, entry, d)),
        unconfirmed: unconfirmedText(entry.verify),
        site: siteName(entry.source.url),
        source: sourceText(entry),
        entryArt: entryArt(entry),
        cardArt: cardArt(nicknamed, catalog),
        unlinkedArt: cardArt({ ...nicknamed, catalogId: undefined }, catalog),
        addTarget: addTarget(entry, catalog).catalogId,
        aliasMatches: ALIAS_QUERIES.map((q) => aliasMatch(entry, q)),
        perks: choiceCombinations(entry).flatMap((choices) => (instantiate(entry, choices).preferredFor ?? []).map(perkText)),
      };
    });
  });
}

/** Custom cards: badge colours (valid, odd and missing) and foreign fees. */
function customCases() {
  const colours = [undefined, '#FFFFFF', '#000000', '#FFD700', '#1A4C8B', '#7F7F7F', '#767676', ' #00A86B ', '#abc', 'red', '#12345G'];
  const networks: Network[] = ['visa', 'mastercard', 'amex', 'discover'];
  return colours.map((color, i) => {
    const card: Card = { id: `custom-${i}`, name: `Custom ${i}`, network: networks[i % 4]!, currency: 'cash', foreignFeePct: [0, 3, 2.7, 1.5][i % 4]!, baseRate: 1, rules: [] };
    if (color !== undefined) card.color = color;
    return { card, art: cardArt(card, catalogs.real), facts: factsLine(card, undefined, DATES[0]) };
  });
}

/** Cap switches of David's cards and of every catalog card, with and without the card's name. */
function capCases() {
  const cards: Card[] = [...wallet.cards];
  for (const name of Object.keys(catalogs) as CatalogName[]) {
    for (const entry of catalogs[name].cards) cards.push(addFromCatalog({ ...wallet, cards: [] }, catalogs[name], entry).card);
  }
  // A badge code and a monthly cap, which no bundled card has.
  cards.push({ id: 'monthly', name: 'Monthly card', shortCode: 'MO', network: 'visa', currency: 'chase_ur', foreignFeePct: 0, baseRate: 1, rules: [{ category: 'restaurant', rate: 5, capUsdPerYear: 500, capPeriod: 'month' }] });
  return cards.flatMap((card) =>
    capSwitches(card).map((sw) => ({ card, key: sw.key, withCard: capSwitchText(card, sw, true), alone: capSwitchText(card, sw, false) })),
  );
}

function currencyCases() {
  const keys = new Set<string>([...Object.keys(catalogs.real.currencies), ...Object.keys(catalogs.fixture.currencies), ...Object.keys(wallet.pointValuesCents), 'citi_ty_unknown', 'x']);
  return [...keys].sort().map((key) => ({ key, real: currencyLabel(key), fixture: currencyLabel(key, catalogs.fixture), none: currencyLabel(key, null) }));
}

function pickCases() {
  const lists: Category[][] = [[], ['restaurant'], ['restaurant', 'gas'], ['airline_direct', 'hotel_direct', 'us_online_retail', 'ev_charging']];
  return lists.flatMap((picks) =>
    [true, false].flatMap((othersOn) => [true, false].flatMap((held) => [true, false].map((on) => ({ picks, othersOn, held, on, text: pickText(picks, othersOn, held, on) })))),
  );
}

const SITES = ['https://creditcards.chase.com/rewards-credit-cards/sapphire/reserve', 'https://www.americanexpress.com/us/', 'http://localhost:8080/x', 'https://a.b.c.co.uk/path?q=1', 'not a url', ''];

test('app text and card faces dump', () => {
  const lists = [[], ['a'], ['a', 'b'], ['a', 'b', 'c'], ['a', 'b', 'c', 'd']];
  const out = {
    dates: DATES,
    aliasQueries: ALIAS_QUERIES,
    entries: entryCases(),
    customs: customCases(),
    caps: capCases(),
    currencies: currencyCases(),
    picks: pickCases(),
    sites: SITES.map((url) => ({ url, site: siteName(url) })),
    lists: lists.map((items) => ({ items, text: listText(items) })),
    cents: [0, 0.05, 0.25, 0.35, 1, 1.25, 1.5, 1.875, 2.05, 2.45, 2.675, 3.15, 6, 16, 0.6, 1.1 * 3, 1.7 * 1.5, 99.95].map((x) => ({ x, text: centsText(x) })),
    unconfirmed: [undefined, [], ['network'], ['foreignFeePct', 'rules', 'somethingNew']].map((fields) => ({ fields: fields ?? null, text: unconfirmedText(fields) })),
    categoryCount: CATEGORIES.length,
    /** The test catalog the "fixture" cases use (tests/fixtures/catalog-fixture.json). */
    fixtureCatalog: catalogs.fixture,
  };
  expect(out.entries.length).toBe(catalogs.real.cards.length + catalogs.fixture.cards.length);
  expect(out.caps.length).toBeGreaterThan(20);
  writeFileSync(OUT, JSON.stringify(out, null, 1) + '\n');
});
