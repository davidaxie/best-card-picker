// Dumps the TypeScript catalog and cap-switch functions' output, with the
// inputs that produced it, so the Swift tests (CatalogParityTests.swift) can
// replay each case and check the two ports agree word for word.
// Run: ios/scripts/ts-parity.sh
import { writeFileSync } from 'node:fs';
import { expect, test } from 'vitest';
import cardsJson from '../../../data/cards.json';
import catalogJson from '../../../data/catalog.json';
import fixtureJson from '../../../tests/fixtures/catalog-fixture.json';
import {
  addFromCatalog,
  applyCatalog,
  capKey,
  capSwitches,
  capSwitchOn,
  carryCapState,
  changeLines,
  choiceCombinations,
  currentQuarters,
  dateText,
  datesText,
  daysBetween,
  earnFieldsEqual,
  earnLines,
  earnSummary,
  hasUpdate,
  instantiate,
  isStale,
  keepMine,
  linkCatalog,
  markEdited,
  networkName,
  rateText,
  resolveChoices,
  rollCapPeriods,
  searchCatalog,
  searchWords,
  setCapSwitch,
  setQuarterActive,
  uniqueCardId,
  unscoredLines,
  usdText,
  validateCatalogFile,
  wouldBePickFor,
  type CapState,
  type Card,
  type CardsFile,
  type CatalogEntry,
  type CatalogFile,
  type CatalogFilter,
  type Rule,
} from '../../../src/engine';

const OUT = 'ios/Packages/BestCardEngine/Tests/BestCardEngineTests/Resources/ts_catalog.json';
/** Today in the plan, the AA change, and the day after the last fixture quarter. */
const DATES = ['2026-12-10', '2027-01-24', '2027-04-01'] as const;
const TODAY = DATES[0];

const real = catalogJson as unknown as CatalogFile;
const fixture = fixtureJson as unknown as CatalogFile;
const wallet = cardsJson as unknown as CardsFile;
const catalogs = { real, fixture } as const;
/** A wallet holding only Freedom Unlimited (1.5x on everything else), so most entries win somewhere. */
const oneCardWallet: CardsFile = { ...wallet, cards: wallet.cards.filter((c) => c.id === 'chase-freedom-unlimited') };
type CatalogName = keyof typeof catalogs;

const clone = <T>(x: T): T => JSON.parse(JSON.stringify(x)) as T;
const withId = (id: string, card: Omit<Card, 'id'>): Card => ({ id, ...card });

function addDays(date: string, days: number): string {
  const d = new Date(`${date}T00:00:00Z`);
  d.setUTCDate(d.getUTCDate() + days);
  return d.toISOString().slice(0, 10);
}

function switchesOut(card: Card) {
  return capSwitches(card).map((s) => ({ cardId: s.cardId, key: s.key, categories: s.categories, capUsd: s.capUsd, period: s.period, rules: s.rules.length }));
}

/** Every entry under every answer combination: the card, its text and where it would be picked. */
function entryCases(name: CatalogName) {
  const cat = catalogs[name];
  return cat.cards.flatMap((entry) => {
    const def = instantiate(entry);
    const staleDates = [TODAY, addDays(entry.source.checkedOn, 120), addDays(entry.source.checkedOn, 121)];
    return choiceCombinations(entry).map((choices) => {
      const card = instantiate(entry, choices);
      const asCard = withId(entry.catalogId, card);
      const cents = cat.currencies[card.currency]!.defaultCents;
      return {
        catalog: name,
        catalogId: entry.catalogId,
        choices,
        card: withId('', card),
        earnLines: DATES.map((d) => earnLines(card, cents, d)),
        earnSummary: DATES.map((d) => earnSummary(card, d)),
        unscored: DATES.map((d) => unscoredLines(entry, choices, d)),
        currentQuarters: DATES.map((d) => currentQuarters(entry, d).map((q) => q.id)),
        changeFromDefault: changeLines(card, def, cat, entry, TODAY),
        changeToDefault: changeLines(def, card, cat),
        capSwitches: switchesOut(asCard),
        pickFor: wouldBePickFor(wallet, asCard, {}, TODAY),
        pickForAgainstOne: wouldBePickFor(oneCardWallet, asCard, {}, DATES[1]),
        staleDates,
        stale: staleDates.map((d) => isStale(entry, d)),
      };
    });
  });
}

/** Search: queries times filter sets, on both catalogs. */
function searchCases() {
  const queries = ['', 'res', 'sapphire', 'Chase', 'amex gold', 'american express', 'café', 'CAFE', 'hôtel', 'citi aa', 'x', 'delta', 'cash', 'venture one', 'aviator', 'boa', 'test', '  travel  card ', 'zzz'];
  const filterSets: CatalogFilter[][] = [[], ['noAnnualFee'], ['noForeignFee'], ['cash'], ['travel', 'airline'], ['hotel', 'noAnnualFee'], ['noAnnualFee', 'noForeignFee', 'cash', 'travel', 'airline', 'hotel']];
  return (Object.keys(catalogs) as CatalogName[]).flatMap((name) =>
    queries.flatMap((query) => filterSets.map((filters) => ({ catalog: name, query, filters, ids: searchCatalog(catalogs[name], query, filters).map((e) => e.catalogId) }))),
  );
}

/** Adding several entries in a row to David's cards: ids, point values and the date. */
function addCases() {
  const steps: { catalog: CatalogName; catalogId: string; choices?: Record<string, string[]>; today?: string }[] = [
    { catalog: 'real', catalogId: 'usbank-cash-plus', choices: { five: ['utilities', 'cell_phone'], two: ['grocery'] } },
    { catalog: 'real', catalogId: wallet.cards[0]!.id },
    { catalog: 'real', catalogId: wallet.cards[0]!.id, today: TODAY },
    { catalog: 'fixture', catalogId: 'test-hotel' },
    { catalog: 'fixture', catalogId: 'test-airline', choices: { bag: ['nope'] } },
    { catalog: 'fixture', catalogId: 'test-rotating', choices: { quarters: ['2027-q1'] }, today: '2027-01-02' },
  ];
  let file = clone(wallet);
  return steps.map((s) => {
    const cat = catalogs[s.catalog];
    const entry = cat.cards.find((e) => e.catalogId === s.catalogId)!;
    const r = addFromCatalog(file, cat, entry, s.choices, s.today);
    file = r.file;
    return { ...s, card: r.card, addedCurrencies: r.addedCurrencies, file: r.file };
  });
}

/** Migration links on David's cards, and on a fixture wallet that covers each branch. */
function linkCases() {
  const travel = fixture.cards.find((e) => e.catalogId === 'test-travel')!;
  const choice = fixture.cards.find((e) => e.catalogId === 'test-choice')!;
  const hotel = fixture.cards.find((e) => e.catalogId === 'test-hotel')!;
  const edited = withId('test-choice', instantiate(choice));
  delete edited.catalogId;
  delete edited.catalogRevision;
  delete edited.catalogChoices;
  edited.baseRate = 3;
  const renamed = withId('test-travel-old', instantiate(travel));
  delete renamed.catalogId;
  delete renamed.catalogRevision;
  renamed.note = 'notes never count';
  const linkedAlready = withId('test-hotel', instantiate(hotel));
  linkedAlready.catalogRevision = 0;
  const other: Card = { id: 'my-own-card', name: 'My own card', network: 'visa', currency: 'pts', foreignFeePct: 0, baseRate: 1, rules: [] };
  const fixtureWallet: CardsFile = { version: 1, updated: TODAY, pointValuesCents: { pts: 1, air: 1.2, bank_cash: 1 }, cards: [renamed, edited, linkedAlready, other] };
  return [
    { catalog: 'real' as const, input: wallet, ...linkCatalog(wallet, real) },
    { catalog: 'fixture' as const, input: fixtureWallet, ...linkCatalog(fixtureWallet, fixture) },
  ];
}

/** Update card, Reset and Keep mine, on a card the user named, coloured and turned off. */
function applyCases() {
  const entries = [...fixture.cards.map((e) => ['fixture', e] as const), ...real.cards.filter((e) => e.options?.length).slice(0, 6).map((e) => ['real', e] as const)];
  return entries.flatMap(([name, entry]) => {
    const combos = choiceCombinations(entry);
    const other = combos[combos.length - 1]!;
    const mine: Card = { ...withId(`${entry.catalogId}-2`, instantiate(entry, combos[0])), name: 'My card', shortCode: 'MC', color: '#123456', enabled: false, last4: '1234', catalogRevision: 0 };
    const plain: Card = withId(entry.catalogId, instantiate(entry));
    return [
      { catalog: name, catalogId: entry.catalogId, card: mine, saved: null, applied: applyCatalog(mine, entry), kept: keepMine(mine, entry), hasUpdate: hasUpdate(mine, catalogs[name]) },
      { catalog: name, catalogId: entry.catalogId, card: mine, saved: other, applied: applyCatalog(mine, entry, other), kept: keepMine(mine, entry), hasUpdate: hasUpdate(mine, catalogs[name]) },
      { catalog: name, catalogId: entry.catalogId, card: plain, saved: null, applied: applyCatalog(plain, entry), kept: keepMine(plain, entry), hasUpdate: hasUpdate(plain, catalogs[name]) },
    ];
  });
}

/** Turning rotating quarters on and off, the card after each step. */
function quarterCases() {
  const sequence: [string, boolean][] = [
    ['q1', true], ['q2', true], ['q1', false], ['q1', true], ['q1', true], ['q2', false], ['q1', false], ['q1', false], ['nope', true],
  ];
  const rotating = [...real.cards.filter((e) => e.quarters?.length).map((e) => ['real', e] as const), ['fixture', fixture.cards.find((e) => e.catalogId === 'test-rotating')!] as const];
  return rotating.map(([name, entry]) => {
    const ids = entry.quarters!.map((q) => q.id);
    const steps = sequence.map(([q, on]) => ({ quarterId: q === 'q1' ? ids[0]! : q === 'q2' ? ids[1]! : q, on }));
    let card = withId(entry.catalogId, instantiate(entry));
    const start = card;
    const after = steps.map((s) => (card = setQuarterActive(card, entry, s.quarterId, s.on)));
    // Turned on, then changed (an older revision or an edit), then turned off: every rule dated to the quarter goes.
    const on = setQuarterActive(start, entry, ids[0]!, true);
    const editedOn = { ...on, rules: on.rules.map((r) => (r.from === entry.quarters![0]!.from ? { ...r, rate: r.rate + 1, usOnly: !r.usOnly } : r)) };
    const edited = { start: editedOn, after: setQuarterActive(editedOn, entry, ids[0]!, false) };
    return { catalog: name, catalogId: entry.catalogId, start, steps, after, edited };
  });
}

/** Saved answers that fit, don't fit, or name unknown options and quarters. */
function resolveCases() {
  const all = [...real.cards.map((e) => ['real', e] as const), ...fixture.cards.map((e) => ['fixture', e] as const)];
  return all
    .filter(([, e]) => e.options?.length || e.quarters?.length)
    .flatMap(([name, entry]) => {
      const opt = entry.options?.[0];
      const ids = opt?.choices.map((c) => c.id) ?? [];
      const quarterIds = entry.quarters?.map((q) => q.id) ?? [];
      const saved: (Record<string, string[]> | null)[] = [
        null,
        {},
        { unknown: ['x'] },
        { quarters: ['nope', ...[...quarterIds].reverse()] },
        { quarters: [] },
      ];
      if (opt) {
        saved.push(
          { [opt.id]: ids.slice(-opt.pick).reverse() },
          { [opt.id]: ['nope'] },
          { [opt.id]: ids.slice(0, opt.pick + 1) },
          { [opt.id]: Array(opt.pick).fill(ids[0]!) },
          { [opt.id]: [] },
        );
      }
      return saved.map((s) => ({ catalog: name, catalogId: entry.catalogId, saved: s, ...resolveChoices(entry, s ?? undefined) }));
    });
}

function uniqueIdCases() {
  const long = 'a'.repeat(39) + '-b';
  const longDash = 'a'.repeat(38) + '-bc';
  return [
    { base: 'amex-gold', taken: [] as string[] },
    { base: 'amex-gold', taken: ['amex-gold'] },
    { base: 'amex-gold', taken: ['amex-gold', 'amex-gold-2', 'amex-gold-3'] },
    { base: 'amex-gold', taken: ['amex-gold', 'amex-gold-3'] },
    { base: long, taken: [long] },
    { base: longDash, taken: [longDash] },
    { base: long, taken: [long, ...Array.from({ length: 9 }, (_, i) => `${'a'.repeat(39)}-${i + 2}`)] },
  ].map((c) => ({ ...c, id: uniqueCardId(c.base, c.taken) }));
}

/** Editor saves: which changes mark a catalog card edited, and which earn the same. */
function editCases() {
  return fixture.cards.flatMap((entry) => {
    const before = withId(entry.catalogId, instantiate(entry));
    const variants: [string, Card][] = [
      ['note', { ...before, note: 'changed' }],
      ['name', { ...before, name: 'Renamed', shortCode: 'RN', color: '#000000', last4: '9876' }],
      ['baseRate', { ...before, baseRate: before.baseRate + 0.5 }],
      ['ruleOrder', { ...before, rules: [...before.rules].reverse() }],
      ['ruleNote', { ...before, rules: before.rules.map((r) => ({ ...r, note: 'x', verify: true })) }],
      ['ruleCap', { ...before, rules: before.rules.map((r, i) => (i === 0 ? { ...r, capUsdPerYear: 1234 } : r)) }],
      ['tinyRate', { ...before, rules: before.rules.map((r, i) => (i === 0 ? { ...r, rate: r.rate + 0.00001 } : r)) }],
      ['tinyFee', { ...before, foreignFeePct: before.foreignFeePct + 0.00001 }],
      ['capPeriodYear', { ...before, rules: before.rules.map((r) => (r.capUsdPerYear !== undefined && r.capPeriod === undefined ? { ...r, capPeriod: 'year' as const } : r)) }],
      ['usOnlyFalse', { ...before, rules: before.rules.map((r) => (r.usOnly === undefined ? { ...r, usOnly: false } : r)) }],
      ['dropRule', { ...before, rules: before.rules.slice(1) }],
      ['network', { ...before, network: before.network === 'visa' ? 'mastercard' : 'visa' }],
      ['perkReason', { ...before, preferredFor: (before.preferredFor ?? []).map((p) => ({ ...p, reason: 'other words' })) }],
      ['addPerk', { ...before, preferredFor: [...(before.preferredFor ?? []), { category: 'dining', reason: 'why' }] }],
      ['edited', { ...before, baseRate: 9, catalogEdited: true }],
      ['noCatalog', (() => { const c: Card = { ...before, baseRate: 9 }; delete c.catalogId; return c; })()],
    ];
    return variants.map(([change, after]) => ({ catalogId: entry.catalogId, change, before, after, equal: earnFieldsEqual(before, after), marked: markEdited(before, after) }));
  });
}

function hasUpdateCases() {
  const entry = fixture.cards.find((e) => e.catalogId === 'test-travel')!;
  const base = withId('test-travel', instantiate(entry));
  return [undefined, 0, entry.revision - 1, entry.revision, entry.revision + 1].flatMap((rev) => {
    const card: Card = { ...base };
    if (rev === undefined) delete card.catalogRevision;
    else card.catalogRevision = rev;
    const unknown: Card = { ...card, catalogId: 'gone' };
    return [
      { card, hasUpdate: hasUpdate(card, fixture) },
      { card: unknown, hasUpdate: hasUpdate(unknown, fixture) },
    ];
  });
}

function textCases() {
  const ranges: { from?: string; until?: string }[] = [{}, { from: '2027-01-24' }, { until: '2026-12-31' }, { from: '2027-01-01', until: '2027-03-31' }];
  return {
    dateText: ['2027-01-24', '2026-12-31', '2028-02-29', '2026-10-01'].map((date) => ({ date, text: dateText(date) })),
    usdText: [0, 0.01, 0.5, 1, 7.99, 95, 999.99, 1000, 1500.5, 50000, 1234567.891, 25000.004].map((amount) => ({ amount, text: usdText(amount) })),
    rateText: ([[1, 'cash'], [1.5, 'bofa_cash'], [2, 'ur'], [1.25, 'pts'], [0.33333333, 'cash'], [10, 'hilton'], [5, 'citi_cash']] as const).map(([rate, currency]) => ({ rate, currency, text: rateText(rate, currency) })),
    networkName: (['visa', 'mastercard', 'amex', 'discover'] as const).map((network) => ({ network, text: networkName(network) })),
    datesText: ranges.map((r) => ({ ...r, text: datesText(r) })),
    daysBetween: [['2026-12-10', '2027-04-09'], ['2028-02-28', '2028-03-01'], ['2027-02-28', '2027-03-01'], ['2026-12-10', '2026-12-10'], ['2027-01-01', '2026-12-31']].map(([from, to]) => ({ from: from!, to: to!, days: daysBetween(from!, to!) })),
    searchWords: ['Café Rewards+', 'Hôtel  Card', 'AAdvantage® Platinum Select', 'Chase Sapphire Reserve®', 'U.S. Bank Cash+', 'Ünïcödé — test 42', ''].map((text) => ({ text, words: searchWords(text) })),
  };
}

/** Catalog cards with caps, plus every rotating card with all its quarters on. */
function cappedCards(): Card[] {
  const all = [...real.cards, ...fixture.cards];
  const plain = all.map((e) => withId(e.catalogId, instantiate(e)));
  const rotating = all
    .filter((e) => e.quarters?.length)
    .map((e) => e.quarters!.reduce((c, q) => setQuarterActive(c, e, q.id, true), withId(`${e.catalogId}-quarters`, instantiate(e))));
  return [...plain, ...rotating].filter((c) => capSwitches(c).length);
}

/** Cap switches on cards with yearly, quarterly, monthly and shared caps, through set and roll. */
function capCases() {
  const cards = cappedCards();
  const ops = [
    { sw: 0, reached: true, spentKind: 'unchanged', date: '2026-12-10' },
    { sw: 0, spentKind: 'amount', spent: 200, date: '2026-12-11' },
    { sw: 0, reached: false, spentKind: 'unchanged', date: '2026-12-12' },
    { sw: 0, spentKind: 'amount', spent: 1e9, date: '2026-12-12' },
    { sw: 0, spentKind: 'clear', date: '2026-12-13' },
    { sw: -1, reached: true, spentKind: 'unchanged', date: '2026-12-31' },
  ] as const;
  const rollDates = ['2026-12-31', '2027-01-01', '2027-04-01', '2028-01-01'];
  const switchDates = ['2026-09-30', '2026-12-10', '2027-01-01', '2027-04-01', '2028-01-01'];
  return cards
    .map((card) => {
      const switches = capSwitches(card);
      let state: CapState = { other: { dining: { reached: true } } };
      const steps = ops.map((op) => {
        const sw = switches.at(op.sw)!;
        const patch: { reached?: boolean; usedUsd?: number | null } = {};
        if ('reached' in op) patch.reached = op.reached;
        if (op.spentKind === 'clear') patch.usedUsd = null;
        if (op.spentKind === 'amount') patch.usedUsd = op.spent;
        state = setCapSwitch(state, sw, patch, op.date);
        return { op, state, on: switches.map((s) => capSwitchOn(state, s)) };
      });
      const rolled = rollDates.map((d) => ({ date: d, state: rollCapPeriods(state, [card], d) }));
      const onDate = switchDates.map((d) => ({ date: d, keys: capSwitches(card, d).map((s) => s.key) }));
      return { card, switches: switchesOut(card), ruleKeys: card.rules.map((r) => (r.capUsdPerYear === undefined ? null : capKey(r))), steps, rolled, onDate };
    });
}

/** Cap switches kept when a card's rules change: renamed, moved to a parent or child, ungrouped, dropped, or a new id. */
function carryCases() {
  return cappedCards().flatMap((card) => {
    const entries: Record<string, { reached?: boolean; usedUsd?: number; period?: string }> = { orphan: { reached: true } };
    capSwitches(card).forEach((s, i) => (entries[s.key] = i % 2 ? { usedUsd: 100 * (i + 1) } : { reached: true, period: '2026-Q4' }));
    const state: CapState = { other: { gas: { reached: true } }, [card.id]: entries };
    const map = (f: (r: Rule) => Rule | null): Card => ({ ...card, rules: card.rules.map(f).filter((r): r is Rule => r !== null) });
    const variants: Card[] = [
      card,
      map((r) => (r.category === 'gas_ev' ? { ...r, category: 'gas' } : r)),
      map((r) => (r.category === 'gas' ? { ...r, category: 'gas_ev' } : r)),
      map((r) => (r.category === 'us_supermarket' ? { ...r, category: 'whole_foods' } : r)),
      map((r) => (r.capGroup !== undefined ? { ...r, capGroup: undefined } : r)),
      map((r) => (r.capUsdPerYear === undefined ? r : { ...r, capGroup: 'new' })),
      map((r) => (r.capUsdPerYear === undefined ? r : null)),
      { ...card, id: `${card.id}-copy` },
    ];
    return variants.map((after) => ({ state, before: card, after: JSON.parse(JSON.stringify(after)) as Card, result: carryCapState(state, card, after) }));
  });
}

/** Fixture catalogs both validators must refuse. Unknown fields are left out: Swift ignores them by design. */
function invalidCases() {
  const muts: [string, (c: any) => void][] = [
    ['version', (c) => (c.version = 2)],
    ['updated', (c) => (c.updated = '2026-13-01')],
    ['noCurrencies', (c) => (c.currencies = {})],
    ['defaultCents', (c) => (c.currencies.pts.defaultCents = 101)],
    ['tierFirst', (c) => (c.currencies.bank_cash.tiers[0].cents = 1.1)],
    ['tierCount', (c) => c.currencies.bank_cash.tiers.splice(1)],
    ['noCards', (c) => (c.cards = [])],
    ['badId', (c) => (c.cards[0].catalogId = 'Bad_ID')],
    ['duplicateId', (c) => (c.cards[1].catalogId = c.cards[0].catalogId)],
    ['replacesTwice', (c) => (c.cards[1].replaces = ['test-travel-old'])],
    ['revision', (c) => (c.cards[0].revision = 0)],
    ['fee', (c) => (c.cards[0].annualFeeUsd = -1)],
    ['http', (c) => (c.cards[0].source.url = 'http://example.com')],
    ['checkedOn', (c) => (c.cards[0].source.checkedOn = '2026-02-30')],
    ['feeChangeDate', (c) => (c.cards[0].feeChange.from = '2027-1-1')],
    ['currency', (c) => (c.cards[0].card.currency = 'mystery')],
    ['replacedByOpen', (c) => (c.cards[0].replacedBy = 'test-old')],
    ['replacedByMissing', (c) => (c.cards[5].replacedBy = 'test-gone')],
    ['unscoredDates', (c) => (c.cards[0].unscored[0] = { text: 'x', from: '2027-02-01', until: '2027-01-01' })],
    ['optionId', (c) => (c.cards[1].options[0].id = 'quarters')],
    ['optionDuplicate', (c) => c.cards[1].options.push(clone(c.cards[1].options[0]))],
    ['choiceDuplicate', (c) => (c.cards[1].options[0].choices[1].id = c.cards[1].options[0].choices[0].id)],
    ['pick', (c) => (c.cards[1].options[0].pick = c.cards[1].options[0].choices.length)],
    ['defaultCount', (c) => (c.cards[1].options[0].default = [])],
    ['defaultUnknown', (c) => (c.cards[1].options[0].default = ['nope'])],
    ['choiceCurrency', (c) => (c.cards[2].options[0].choices[0].set = { currency: 'mystery' })],
    ['choiceNetwork', (c) => (c.cards[2].options[0].choices[0].set = { network: 'jcb' })],
    ['perkCategory', (c) => (c.cards[1].options[0].choices[0].addPreferredFor = [{ category: 'groceries', reason: 'x' }])],
    ['ruleCategory', (c) => (c.cards[1].options[0].choices[0].addRules = [{ category: 'groceries', rate: 3 }])],
    ['capGroup', (c) => (c.cards[1].options[0].choices[1].addRules[0].capUsdPerYear = 3000)],
    ['quarterId', (c) => (c.cards[3].quarters[1].id = c.cards[3].quarters[0].id)],
    ['quarterDates', (c) => (c.cards[3].quarters[1].until = '2026-12-31')],
    ['quarterActivateBy', (c) => (c.cards[3].quarters[0].activateBy = 'soon')],
    ['quarterRules', (c) => (c.cards[3].quarters[0].rules = [])],
    ['quarterRuleDates', (c) => (c.cards[3].quarters[0].rules[0].from = '2026-10-01')],
    ['cardNumber', (c) => c.cards[0].perks.push(`Card ${Array(4).fill('0000').join(' ')}`)],
    ['manyCombos', (c) => c.cards[2].options.push({ id: 'many', question: 'Pick six', pick: 6, default: ['c0', 'c1', 'c2', 'c3', 'c4', 'c5'], choices: Array.from({ length: 12 }, (_, i) => ({ id: `c${i}`, label: `Choice ${i}` })) })],
  ];
  return muts.map(([name, mutate]) => {
    const catalog = clone(fixtureJson) as any;
    mutate(catalog);
    const errors = validateCatalogFile(catalog).errors;
    expect(errors.length, name).toBeGreaterThan(0);
    return { name, errors, catalog: JSON.stringify(catalog) };
  });
}

test('dump TypeScript catalog output for the Swift parity tests', () => {
  expect(validateCatalogFile(real).errors).toEqual([]);
  expect(validateCatalogFile(fixture).errors).toEqual([]);
  const entries = [...entryCases('real'), ...entryCases('fixture')];
  expect(entries.length).toBeGreaterThan(300);
  const sections: Record<string, unknown> = {
    search: searchCases(),
    add: addCases(),
    link: linkCases(),
    apply: applyCases(),
    quarters: quarterCases(),
    resolve: resolveCases(),
    uniqueId: uniqueIdCases(),
    edit: editCases(),
    hasUpdate: hasUpdateCases(),
    text: textCases(),
    caps: capCases(),
    carry: carryCases(),
    invalid: invalidCases(),
  };
  const line = (x: unknown) => JSON.stringify(x);
  const body = Object.entries(sections).map(([k, v]) => `${line(k)}:${Array.isArray(v) ? `[\n${v.map(line).join(',\n')}\n]` : line(v)}`);
  writeFileSync(
    OUT,
    `{"generatedFrom":"src/engine (TypeScript), ios/scripts/parity/catalog.test.ts","dates":${line(DATES)},` +
      `"fixture":${line(fixture)},\n"entries":[\n${entries.map(line).join(',\n')}\n],\n${body.join(',\n')}}\n`,
  );
});
