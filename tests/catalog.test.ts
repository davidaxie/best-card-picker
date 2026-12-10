// Catalog logic (src/engine/catalog.ts) on a small hand-made catalog
// (tests/fixtures/catalog-fixture.json) that uses every feature: options,
// quarters, tiers, renames, a discontinued card, fee changes and dated rules.
import { describe, expect, it } from 'vitest';
import {
  addFromCatalog,
  applyCatalog,
  capText,
  changeLines,
  choiceCombinations,
  currentQuarters,
  dateText,
  datesText,
  daysBetween,
  earnFieldsEqual,
  earnLines,
  earnSummary,
  entryForCardId,
  findEntry,
  hasUpdate,
  instantiate,
  isStale,
  keepMine,
  linkCatalog,
  markEdited,
  purchaseCategories,
  QUARTERS_KEY,
  rateText,
  resolveChoices,
  searchCatalog,
  searchWords,
  setQuarterActive,
  uniqueCardId,
  unscoredLines,
  usdText,
  validateCardsFile,
  validateCatalogFile,
  wouldBePickFor,
  type Card,
  type CardsFile,
  type CatalogEntry,
  type CatalogFile,
} from '../src/engine';
import fixtureCards from '../data/cards.json';
import raw from './fixtures/catalog-fixture.json';
import { addChoice } from '../src/options/questions';
import { BUNDLED_CATALOG } from '../src/shared/catalog';

const catalog = raw as unknown as CatalogFile;
const clone = <T>(x: T): T => JSON.parse(JSON.stringify(x)) as T;
const entry = (id: string): CatalogEntry => findEntry(catalog, id)!;
const travel = entry('test-travel');
const choice = entry('test-choice');
const network = entry('test-network');
const rotating = entry('test-rotating');
const airline = entry('test-airline');
const hotel = entry('test-hotel');
const empty: CardsFile = { version: 1, updated: '2026-01-01', pointValuesCents: { cash: 1 }, cards: [] };

/** The validator's errors after `mutate` changes a copy of the fixture. */
function errorsAfter(mutate: (c: Record<string, any>) => void): string[] {
  const c = clone(raw) as Record<string, any>;
  mutate(c);
  return validateCatalogFile(c).errors;
}

describe('validateCatalogFile', () => {
  it('accepts the fixture, every option and quarter combination included', () => {
    expect(validateCatalogFile(raw).errors).toEqual([]);
  });

  it('checks point-value tiers: at least two, the first equal to the default', () => {
    expect(errorsAfter((c) => (c.currencies.bank_cash.tiers[0].cents = 1.1))).toEqual(['currencies.bank_cash.tiers: the first tier must equal defaultCents']);
    expect(errorsAfter((c) => c.currencies.bank_cash.tiers.splice(1))).toEqual(['currencies.bank_cash.tiers: a list of at least two tiers']);
    expect(errorsAfter((c) => (c.currencies.bank_cash.tiers[1].cents = -1))).toEqual(['currencies.bank_cash.tiers[1].cents: number from 0 to 100']);
  });

  it('checks option answers and reserves the quarters key', () => {
    expect(errorsAfter((c) => (c.cards[1].options[0].default = ['dining', 'gas']))).toEqual(['cards[1].options[0].default: 1 different choice ids']);
    expect(errorsAfter((c) => (c.cards[1].options[0].default = ['nope']))).toEqual(['cards[1].options[0].default: 1 different choice ids']);
    expect(errorsAfter((c) => (c.cards[1].options[0].id = QUARTERS_KEY))).toEqual(['cards[1].options[0].id: lowercase letters, digits, - and _, not "quarters"']);
    expect(errorsAfter((c) => (c.cards[1].options[0].choices[1].id = 'dining'))).toEqual(['cards[1].options[0].choices: duplicate choice id']);
    expect(errorsAfter((c) => (c.cards[1].options[0].pick = 3))).toContain('cards[1].options[0].pick: whole number from 1 to one less than the number of choices');
  });

  it('dates quarter rules from the quarter only, and needs until on or after from', () => {
    expect(errorsAfter((c) => (c.cards[3].quarters[0].rules[0].from = '2026-10-01'))).toEqual(['cards[3].quarters[0].rules[0]: quarter rules take their dates from the quarter']);
    expect(errorsAfter((c) => (c.cards[3].quarters[1].until = '2026-12-31'))).toEqual(['cards[3].quarters[1]: until is before from']);
    expect(errorsAfter((c) => (c.cards[3].quarters[1].from = '2027-02-30'))).toEqual(['cards[3].quarters[1].from: must be a real YYYY-MM-DD date']);
  });

  it('keeps renames consistent', () => {
    expect(errorsAfter((c) => (c.cards[0].replacedBy = 'test-old'))).toEqual(['cards[0]: only a discontinued card has replacedBy or replacedOn']);
    expect(errorsAfter((c) => (c.cards[5].replacedBy = 'test-gone'))).toEqual(['cards[5].replacedBy: no catalog entry "test-gone"']);
    expect(errorsAfter((c) => c.cards[1].replaces = ['test-travel-old'])).toEqual(['cards[1]: id "test-travel-old" also links to test-travel']);
    expect(errorsAfter((c) => (c.cards[1].catalogId = 'test-travel'))).toEqual(['cards[1].catalogId: duplicate "test-travel"']);
  });

  it('checks every card an entry can produce against the cards.json rules', () => {
    // The gas choice's capped rule disagrees with its group's cap.
    const errors = errorsAfter((c) => (c.cards[1].options[0].choices[1].addRules[0].capUsdPerYear = 3000));
    expect(errors).toHaveLength(1);
    expect(errors[0]).toMatch(/^cards\[1\] with \{"choice":\["gas"\]\}: /);
  });

  it('refuses an entry with more than 1000 answer combinations', () => {
    const errors = errorsAfter((c) => {
      const choices = Array.from({ length: 12 }, (_, i) => ({ id: `c${i}`, label: `Choice ${i}` }));
      c.cards[2].options.push({ id: 'many', question: 'Pick six', pick: 6, default: ['c0', 'c1', 'c2', 'c3', 'c4', 'c5'], choices });
    });
    expect(errors).toEqual(['cards[2]: more than 1000 option combinations']);
  });

  it('checks links, colours and unknown fields', () => {
    expect(errorsAfter((c) => (c.cards[0].source.url = 'http://example.com/x'))).toEqual(['cards[0].source.url: an https link']);
    expect(errorsAfter((c) => (c.cards[0].art.color2 = 'navy'))).toEqual(['cards[0].art.color2: must look like #1A4C8B']);
    expect(errorsAfter((c) => (c.cards[0].card.last4 = '1234'))).toEqual(['cards[0].card: unknown field "last4"']);
    expect(errorsAfter((c) => (c.cards[0].bonus = 'x'))).toEqual(['cards[0]: unknown field "bonus"']);
  });

  it('refuses anything that looks like a card number, wherever it is', () => {
    const number = ['4111', '1111', '1111', '1111'].join(' ');
    expect(errorsAfter((c) => c.cards[0].perks.push(`Card ${number}`))).toEqual([
      'catalog.json.cards[0].perks[2]: looks like a card number; card numbers are never stored',
    ]);
  });

  it('never repeats a card-shaped value in its messages', () => {
    const number = Array(4).fill('0000').join('-'); // built at runtime: card-shaped, not a real number
    const errors = errorsAfter((c) => {
      c.cards[0].replaces = [number];
      c.currencies[number] = c.currencies.pts;
    });
    expect(errors.length).toBeGreaterThan(1);
    expect(errors.join('\n')).not.toContain(number);
    expect(errors.some((e) => e.includes('[card number removed]'))).toBe(true);
  });
});

describe('instantiating an entry', () => {
  it('uses saved answers that still fit, else the defaults, and lists the ones that did not fit', () => {
    expect(resolveChoices(choice, { choice: ['gas'] })).toEqual({ choices: { choice: ['gas'] }, invalid: [] });
    expect(resolveChoices(choice, { choice: ['nope'] })).toEqual({ choices: { choice: ['dining'] }, invalid: ['choice'] });
    expect(resolveChoices(choice, { choice: ['gas', 'dining'] })).toEqual({ choices: { choice: ['dining'] }, invalid: ['choice'] });
    expect(resolveChoices(choice, undefined)).toEqual({ choices: { choice: ['dining'] }, invalid: [] });
    // Quarters keep known ids only, in catalog order.
    expect(resolveChoices(rotating, { quarters: ['2027-q1', 'bogus', '2026-q4'] }).choices).toEqual({ quarters: ['2026-q4', '2027-q1'] });
  });

  it('adds choice rules after the entry rules and records the answers', () => {
    const card = instantiate(choice);
    expect(card.rules.map((r) => [r.category, r.rate, r.capGroup])).toEqual([
      ['us_supermarket', 2, 'q'],
      ['wholesale_club', 2, 'q'],
      ['restaurant', 3, 'q'],
    ]);
    expect(card.catalogId).toBe('test-choice');
    expect(card.catalogRevision).toBe(1);
    expect(card.catalogChoices).toEqual({ choice: ['dining'] });
    expect(card.verify).toEqual(['network']);
    expect(instantiate(choice, { choice: ['home'] }).rules).toHaveLength(2);
  });

  it('applies choices that set the network and base rate', () => {
    expect(instantiate(network)).toMatchObject({ network: 'mastercard', baseRate: 2 });
    expect(instantiate(network, { network: ['discover'], pay: ['card'] })).toMatchObject({ network: 'discover', baseRate: 1 });
  });

  it('dates the rules of an activated quarter and leaves cards without answers bare', () => {
    const none = instantiate(rotating);
    expect(none.rules).toEqual([]);
    expect(none.catalogChoices).toBeUndefined();
    const q1 = instantiate(rotating, { quarters: ['2027-q1'] });
    expect(q1.rules).toEqual([
      { category: 'streaming', rate: 5, capUsdPerYear: 1500, capPeriod: 'quarter', capGroup: 'q2027-1', verify: true, from: '2027-01-01', until: '2027-03-31' },
    ]);
    expect(q1.catalogChoices).toEqual({ quarters: ['2027-q1'] });
  });

  it('never changes the catalog entry', () => {
    const before = JSON.stringify(choice);
    instantiate(choice, { choice: ['gas'] }).rules.push({ category: 'general', rate: 9 });
    expect(JSON.stringify(choice)).toBe(before);
  });

  it('lists every answer combination', () => {
    expect(choiceCombinations(travel)).toEqual([{}]);
    expect(choiceCombinations(choice)).toEqual([{ choice: ['dining'] }, { choice: ['gas'] }, { choice: ['home'] }]);
    expect(choiceCombinations(network)).toHaveLength(4);
    expect(choiceCombinations(rotating)).toEqual([{}, { quarters: ['2026-q4'] }, { quarters: ['2027-q1'] }, { quarters: ['2026-q4', '2027-q1'] }]);
  });
});

describe('adding, editing and updating', () => {
  it('adds at the end, with the catalog point value only for a new currency', () => {
    const first = addFromCatalog(empty, catalog, travel, undefined, '2026-12-10');
    expect(first.card.id).toBe('test-travel');
    expect(first.addedCurrencies).toEqual(['pts']);
    expect(first.file.pointValuesCents).toEqual({ cash: 1, pts: 1 });
    expect(first.file.updated).toBe('2026-12-10');
    expect(validateCardsFile(first.file).errors).toEqual([]);

    const second = addFromCatalog(first.file, catalog, travel);
    expect(second.file.cards.map((c) => c.id)).toEqual(['test-travel', 'test-travel-2']);
    expect(second.addedCurrencies).toEqual([]);
    expect(second.file.updated).toBe('2026-12-10');

    const mine = addFromCatalog({ ...empty, pointValuesCents: { air: 2 } }, catalog, airline);
    expect(mine.file.pointValuesCents).toEqual({ air: 2 });
    expect(mine.addedCurrencies).toEqual([]);
  });

  it('never changes the file it adds to', () => {
    const before = JSON.stringify(empty);
    addFromCatalog(empty, catalog, choice, { choice: ['gas'] });
    expect(JSON.stringify(empty)).toBe(before);
  });

  it('keeps unique ids within 41 characters', () => {
    expect(uniqueCardId('a', [])).toBe('a');
    expect(uniqueCardId('a', ['a', 'a-2'])).toBe('a-3');
    const long = 'x'.repeat(41);
    expect(uniqueCardId(long, [long])).toBe(`${'x'.repeat(39)}-2`);
    const dash = `${'x'.repeat(38)}-yz`;
    expect(uniqueCardId(dash, [dash])).toBe(`${'x'.repeat(38)}-2`);
  });

  it('compares earn fields only: notes, verify flags, perk reasons and rule order do not count', () => {
    const a = instantiate(airline);
    const b = clone(a);
    b.note = 'Different note';
    b.rules.reverse();
    b.rules[0]!.note = 'x';
    b.rules[0]!.verify = true;
    b.preferredFor![0]!.reason = 'other words';
    b.verify = ['network'];
    expect(earnFieldsEqual(a, b)).toBe(true);
    b.rules[0]!.rate = 3;
    expect(earnFieldsEqual(a, b)).toBe(false);
    const c = clone(a);
    c.rules[0]!.capPeriod = 'year';
    expect(earnFieldsEqual(a, c)).toBe(true);
    c.rules[0]!.usOnly = true;
    expect(earnFieldsEqual(a, c)).toBe(false);
  });

  it('marks a catalog card edited only when its earn fields change', () => {
    const before: Card = { id: 'x', ...instantiate(airline) };
    expect(markEdited(before, { ...before, note: 'mine' }).catalogEdited).toBeUndefined();
    expect(markEdited(before, { ...before, baseRate: 2 }).catalogEdited).toBe(true);
    const plain: Card = { ...before };
    delete plain.catalogId;
    expect(markEdited(plain, { ...plain, baseRate: 2 }).catalogEdited).toBeUndefined();
  });

  it('sees a newer revision, updates with the saved answers and keeps what is personal', () => {
    const card: Card = {
      ...instantiate(network, { network: ['discover'], pay: ['card'] }),
      id: 'mine',
      name: 'My nickname',
      shortCode: 'MY',
      color: '#000000',
      enabled: false,
      last4: '1234',
      catalogRevision: 0,
      catalogEdited: true,
      rules: [],
    };
    expect(hasUpdate(card, catalog)).toBe(true);
    expect(hasUpdate({ ...card, catalogRevision: 1 }, catalog)).toBe(false);
    expect(hasUpdate({ ...card, catalogId: 'nope' }, catalog)).toBe(false);

    const updated = applyCatalog(card, network);
    expect(updated).toMatchObject({ id: 'mine', name: 'My nickname', shortCode: 'MY', color: '#000000', enabled: false, last4: '1234' });
    expect(updated).toMatchObject({ network: 'discover', baseRate: 1, catalogRevision: 1, catalogChoices: { network: ['discover'], pay: ['card'] } });
    expect(updated.rules).toEqual([{ category: 'drugstore', rate: 3 }]);
    expect(updated.catalogEdited).toBeUndefined();

    const bare = applyCatalog({ id: 'b', ...instantiate(travel), shortCode: undefined, color: undefined } as unknown as Card, travel);
    expect('shortCode' in bare || 'color' in bare).toBe(false);

    expect(keepMine(card, network)).toMatchObject({ catalogRevision: 1, catalogEdited: true, rules: [] });
  });

  it('links old cards by id or rename, silently when they earn the same', () => {
    const same: Card = { ...instantiate(travel), id: 'test-travel-old', note: 'my own note' };
    delete same.catalogId;
    delete same.catalogRevision;
    const differs: Card = { ...instantiate(airline), id: 'test-airline', baseRate: 1.5 };
    delete differs.catalogId;
    delete differs.catalogChoices;
    const unrelated: Card = { id: 'unrelated', name: 'Other', network: 'visa', currency: 'cash', foreignFeePct: 0, baseRate: 1, rules: [] };
    const linkedAlready: Card = { ...instantiate(hotel), id: 'test-hotel', catalogId: 'test-hotel', catalogRevision: 1 };
    const file: CardsFile = { ...empty, cards: [same, differs, unrelated, linkedAlready] };

    const { file: out, linked } = linkCatalog(file, catalog);
    expect(linked).toEqual([
      { cardId: 'test-travel-old', catalogId: 'test-travel', differs: false },
      { cardId: 'test-airline', catalogId: 'test-airline', differs: true },
    ]);
    expect(out.cards[0]).toMatchObject({ id: 'test-travel-old', catalogId: 'test-travel', catalogRevision: 2, note: 'my own note' });
    expect(out.cards[0]!.catalogEdited).toBeUndefined();
    expect(out.cards[1]).toMatchObject({ catalogId: 'test-airline', catalogEdited: true, catalogChoices: { bag: ['yes'] }, baseRate: 1.5 });
    expect(out.cards[2]).toEqual(unrelated);
    expect(out.cards[3]).toEqual(linkedAlready);
    expect(entryForCardId(catalog, 'test-travel-old')?.catalogId).toBe('test-travel');
  });

  it('activates and clears rotating quarters on a card', () => {
    const card: Card = { id: 'r', ...instantiate(rotating) };
    const q4 = setQuarterActive(card, rotating, '2026-q4', true);
    expect(q4.rules.map((r) => [r.category, r.from, r.until])).toEqual([
      ['us_supermarket', '2026-10-01', '2026-12-31'],
      ['restaurant', '2026-10-01', '2026-12-31'],
    ]);
    expect(setQuarterActive(q4, rotating, '2026-q4', true)).toBe(q4);
    expect(setQuarterActive(q4, rotating, 'bogus', true)).toBe(q4);
    // A user's own undated restaurant rule stays when the quarter is cleared.
    const both = setQuarterActive({ ...q4, rules: [...q4.rules, { category: 'restaurant', rate: 2 }] }, rotating, '2027-q1', true);
    expect(both.catalogChoices).toEqual({ quarters: ['2026-q4', '2027-q1'] });
    const q1 = setQuarterActive(both, rotating, '2026-q4', false);
    expect(q1.rules.map((r) => [r.category, r.rate, r.from ?? null])).toEqual([
      ['restaurant', 2, null],
      ['streaming', 5, '2027-01-01'],
    ]);
    const off = setQuarterActive(q1, rotating, '2027-q1', false);
    expect(off.catalogChoices).toBeUndefined();
    expect(off.rules).toEqual([{ category: 'restaurant', rate: 2 }]);
  });

  it('shows current and upcoming quarters only', () => {
    expect(currentQuarters(rotating, '2026-12-31').map((q) => q.id)).toEqual(['2026-q4', '2027-q1']);
    expect(currentQuarters(rotating, '2027-01-01').map((q) => q.id)).toEqual(['2027-q1']);
    expect(currentQuarters(rotating, '2027-04-01')).toEqual([]);
  });
});

describe('what Add adds (the button and Enter alike)', () => {
  it("a discontinued card adds its replacement, without the old card's answers", () => {
    const old = entry('test-old');
    expect(addChoice(old, { choice: ['gas'] }, catalog)).toEqual({ target: travel, ready: true });
  });

  it('an open card adds itself with the answers picked; a half-answered pick-two question waits', () => {
    expect(addChoice(choice, { choice: ['gas'] }, catalog)).toEqual({ target: choice, ready: true });
    const plus = findEntry(BUNDLED_CATALOG, 'usbank-cash-plus')!;
    expect(addChoice(plus, {}, BUNDLED_CATALOG).ready).toBe(true);
    expect(addChoice(plus, { five: ['gyms'] }, BUNDLED_CATALOG).ready).toBe(false);
    expect(addChoice(plus, { five: ['gyms', 'clothing'] }, BUNDLED_CATALOG).ready).toBe(true);
  });
});

describe('preview and update text', () => {
  it('formats dates, dollars and rates', () => {
    expect(dateText('2027-01-24')).toBe('Jan 24, 2027');
    expect(usdText(50000)).toBe('$50,000');
    expect(usdText(1500.5)).toBe('$1,500.50');
    expect(usdText(0)).toBe('$0');
    expect(usdText(999.999)).toBe('$1,000');
    expect(rateText(3, 'cash')).toBe('3%');
    expect(rateText(1.5, 'bank_cash')).toBe('1.5%');
    expect(rateText(4, 'pts')).toBe('4x');
    expect(datesText({ from: '2027-01-24' })).toBe('from Jan 24, 2027');
    expect(datesText({ until: '2026-12-31' })).toBe('until Dec 31, 2026');
    expect(datesText({ from: '2027-01-01', until: '2027-03-31' })).toBe('Jan 1, 2027 to Mar 31, 2027');
    expect(datesText({})).toBeNull();
  });

  it('describes caps, shared or not', () => {
    const t = instantiate(travel);
    expect(capText(t.rules.find((r) => r.category === 'us_supermarket')!, t)).toBe('up to $25,000 a year');
    expect(capText(t.rules[0]!, t)).toBeNull();
    const c = instantiate(choice);
    expect(capText(c.rules[0]!, c)).toBe('first $2,500 each quarter, shared');
    const lone = { rules: [c.rules[0]!] };
    expect(capText(c.rules[0]!, lone)).toBe('first $2,500 each quarter');
  });

  it('lists earn lines by value, upcoming rules dated, ended rules gone, base rate last', () => {
    const lines = earnLines(instantiate(travel), 1.5, '2026-12-10');
    expect(lines.map((l) => [l.category, l.rateText, l.centsPerDollar, l.detail])).toEqual([
      ['chase_travel', '5x', 7.5, null],
      ['us_supermarket', '4x', 6, 'up to $25,000 a year · US purchases only'],
      ['restaurant', '3x', 4.5, null],
      ['gas', '2x', 3, 'from Jan 24, 2027'],
      ['streaming', '2x', 3, 'until Dec 31, 2026'],
      [null, '1x', 1.5, null],
    ]);
    expect(lines[2]).toMatchObject({ label: 'Restaurants and food delivery', note: 'Includes delivery.', verify: false });
    expect(lines[4]!.verify).toBe(true);
    expect(lines[5]!.label).toBe('Everything else');
    expect(earnLines(instantiate(travel), 1.5, '2027-01-01').map((l) => l.category)).not.toContain('streaming');
  });

  it('sums a card up in one line from the rules that apply that day', () => {
    expect(earnSummary(instantiate(travel), '2026-12-10')).toBe('5x through Chase Travel · 4x at US supermarkets');
    expect(earnSummary(instantiate(network), '2026-12-10')).toBe('3% at drugstores');
    expect(earnSummary(instantiate(entry('test-old')), '2026-12-10')).toBe('1x on everything');
    expect(earnSummary(instantiate(rotating, { quarters: ['2027-q1'] }), '2026-12-10')).toBe('1% on everything');
    expect(earnSummary(instantiate(rotating, { quarters: ['2027-q1'] }), '2027-01-01')).toBe('5% on streaming');
  });

  it('says what an update changes', () => {
    const theirs = instantiate(travel);
    const mine = clone(theirs);
    mine.network = 'mastercard';
    mine.currency = 'cash';
    mine.foreignFeePct = 3;
    mine.baseRate = 1.5;
    mine.rules = mine.rules.filter((r) => r.category !== 'chase_travel');
    mine.rules.find((r) => r.category === 'restaurant')!.rate = 4;
    mine.rules.push({ category: 'rental_car', rate: 2 });
    expect(changeLines(mine, theirs, catalog, travel, '2026-12-10')).toEqual([
      'Annual fee: $95 → $150 from Jan 24, 2027',
      'Network: Mastercard → Visa',
      'Rewards: Cash back → Test points',
      'Foreign fee: 3% → none',
      'Everything else: 1.5% → 1x',
      'Restaurants and food delivery: 4% at restaurants → 3x at restaurants',
      'Drops 2% on rental cars',
      'Adds 5x through Chase Travel',
    ]);
    // After the fee change the fee line goes.
    expect(changeLines(theirs, theirs, catalog, travel, '2027-02-01')).toEqual([]);
  });

  it('pairs two rules on the same category and dates in order', () => {
    const card = instantiate(travel);
    card.rules = [
      { category: 'restaurant', rate: 3, usOnly: true },
      { category: 'restaurant', rate: 2 },
    ];
    expect(changeLines(card, clone(card), catalog)).toEqual([]);
    const fewer = clone(card);
    fewer.rules.pop();
    expect(changeLines(card, fewer, catalog)).toEqual(['Drops 2x at restaurants']);
    expect(changeLines(fewer, card, catalog)).toEqual(['Adds 2x at restaurants']);
  });

  it('says when a card starts or stops ranking first', () => {
    const yes = instantiate(airline);
    const no = instantiate(airline, { bag: ['no'] });
    expect(changeLines(no, yes, catalog)).toEqual(['Ranks first on Delta: free first checked bag on Delta']);
    expect(changeLines(yes, no, catalog)).toEqual(['No longer ranks first on Delta']);
  });

  it('lists not-counted bonuses that still apply, with their dates', () => {
    expect(unscoredLines(travel, undefined, '2026-12-10')).toEqual(['5x on Lyft rides, until Sep 30, 2027', '3x on cruises, from Feb 1, 2027']);
    expect(unscoredLines(choice, { choice: ['home'] }, '2026-12-10')).toEqual(['3% on home improvement']);
    expect(unscoredLines(choice, undefined, '2026-12-10')).toEqual([]);
  });

  it('labels a card checked more than 120 days ago as maybe out of date', () => {
    expect(daysBetween('2026-12-10', '2027-01-24')).toBe(45);
    expect(daysBetween('2028-02-28', '2028-03-01')).toBe(2);
    expect(isStale(choice, '2026-11-29')).toBe(false); // 120 days after 2026-08-01
    expect(isStale(choice, '2026-11-30')).toBe(true);
  });
});

describe('catalog search', () => {
  const ids = (q: string, f?: Parameters<typeof searchCatalog>[2]) => searchCatalog(catalog, q, f).map((e) => e.catalogId);

  it('splits text into plain lowercase words', () => {
    expect(searchWords('Café Rewards+ 2x')).toEqual(['cafe', 'rewards', '2x']);
  });

  it('matches word starts in names, issuers, issuer aliases and card aliases', () => {
    expect(ids('tes tra')).toEqual(['test-travel']);
    expect(ids('travel plus')).toEqual(['test-travel']);
    expect(ids('hotel cafe')).toEqual(['test-hotel']);
    expect(ids('HÔTEL')).toEqual(['test-hotel']);
    expect(ids('tb choice')).toEqual(['test-choice']);
    expect(ids('ravel')).toEqual([]);
  });

  it('leaves discontinued cards out of the full list, but search finds them', () => {
    expect(ids('')).toEqual(['test-travel', 'test-choice', 'test-network', 'test-rotating', 'test-airline', 'test-hotel']);
    expect(ids('legacy')).toEqual(['test-old']);
  });

  it('applies fee filters together and kind filters as alternatives', () => {
    expect(ids('', ['noAnnualFee'])).toEqual(['test-choice', 'test-network', 'test-rotating', 'test-airline', 'test-hotel']);
    expect(ids('', ['noForeignFee'])).toEqual(['test-travel', 'test-network', 'test-rotating', 'test-airline', 'test-hotel']);
    expect(ids('', ['cash', 'hotel'])).toEqual(['test-choice', 'test-network', 'test-rotating', 'test-hotel']);
    expect(ids('', ['noAnnualFee', 'travel'])).toEqual([]);
    expect(ids('legacy', ['noAnnualFee', 'travel'])).toEqual(['test-old']);
  });
});

describe('would be your pick for', () => {
  const wallet: CardsFile = { ...(clone(fixtureCards) as CardsFile), pointValuesCents: { ...fixtureCards.pointValuesCents, pts: 1 } };

  it('covers every purchase category except the gas_ev umbrella', () => {
    const cats = purchaseCategories();
    expect(cats).not.toContain('gas_ev');
    expect(cats).toEqual(expect.arrayContaining(['gas', 'ev_charging', 'costco_gas', 'hotel_marriott', 'amazon']));
    expect(cats).toHaveLength(33);
  });

  it('lists the categories a new card would win', () => {
    const card: Card = { id: 'test-hotel', ...instantiate(hotel) };
    expect(wouldBePickFor(wallet, card, {}, '2026-12-10')).toEqual(['hotel_marriott']);
  });

  it('counts the card as on, and a card already in the wallet keeps its place', () => {
    const card: Card = { id: 'test-hotel', ...instantiate(hotel), enabled: false };
    expect(wouldBePickFor(wallet, card, { disabledCards: ['test-hotel'] }, '2026-12-10')).toEqual(['hotel_marriott']);
    const inWallet: CardsFile = { ...wallet, cards: [card, ...wallet.cards] };
    expect(wouldBePickFor(inWallet, card, {}, '2026-12-10')).toEqual(['hotel_marriott']);
  });

  it('uses dated rules on the day asked', () => {
    const aa = wallet.cards.find((c) => c.id === 'citi-aa-platinum')!;
    const without: CardsFile = { ...wallet, cards: wallet.cards.filter((c) => c.id !== aa.id) };
    expect(wouldBePickFor(without, aa, {}, '2027-01-23')).not.toContain('aa_hotels_cars');
    expect(wouldBePickFor(without, aa, {}, '2027-01-24')).toContain('aa_hotels_cars');
  });
});
