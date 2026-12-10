// My cards in the extension: fresh installs, migration, Add, Remove and Undo,
// edit, update and review, quarters, cap switches and card faces (PRD 6, 7.6,
// 12). The same cases as MyCardsTests.swift on the iPhone.
import { afterEach, describe, expect, it, vi } from 'vitest';
import {
  capSwitches,
  capSwitchOn,
  changeLines,
  instantiate,
  migrateMerchants,
  recommend,
  rollCapPeriods,
  setCapSwitch,
  validateCardsFile,
  type Card,
  type CardsFile,
  type CatalogFile,
  type Category,
  type MerchantsFile,
} from '../src/engine';
import merchantsData from '../data/merchants.json';
import cardsMain from './fixtures/cards-main.json';
import { cardArt, contrast, CUSTOM_COLOR, entryArt, artLabel, networkText, parseHex } from '../src/shared/art';
import { BUNDLED_CATALOG } from '../src/shared/catalog';
import { decide } from '../src/shared/decide';
import {
  addCard,
  applyCatalogTo,
  cardsWithUpdates,
  importCards,
  keepMineFor,
  newCustomCard,
  removeCards,
  restoreCards,
  saveCard,
  setEnabled,
  setQuarter,
  undoAdd,
  type Wallet,
} from '../src/shared/mycards';
import { clearAllData, defaultState, emptyCardsFile, fixtureCardsFile, loadState, migrateState, onInstalledState, type StoredState } from '../src/shared/state';
import { exportCardsJson, importCardsJson } from '../src/shared/io';
import { hasEnabledCards } from '../src/shared/view';

const catalog = BUNDLED_CATALOG;
const TODAY = '2026-12-10';
const entry = (id: string) => catalog.cards.find((e) => e.catalogId === id)!;
const card = (w: Wallet, id: string) => w.cardsFile.cards.find((c) => c.id === id);

function fixtureState(): StoredState {
  return { ...defaultState(TODAY), cardsFile: fixtureCardsFile() };
}

function linked(): Wallet {
  const s = fixtureState();
  const m = migrateState(s, catalog, TODAY);
  return { cardsFile: m.cardsFile!, capState: s.capState, last4: s.last4, pendingReview: m.pendingReview ?? s.pendingReview };
}

function empty(): Wallet {
  const s = defaultState(TODAY);
  return { cardsFile: s.cardsFile, capState: {}, last4: {}, pendingReview: [] };
}

const merchants = merchantsData as MerchantsFile;

/** What builds before the catalog stored: the bundled cards.json of main, Costco and United entries included. */
function mainState(): StoredState {
  return { ...defaultState(TODAY), cardsFile: structuredClone(cardsMain) as CardsFile };
}

function pick(file: CardsFile, category: Category, date: string): string | null {
  return recommend(file, null, { category, channel: 'in_store', date }, {}).cardId;
}

describe('fresh install and migration', () => {
  it('a fresh install starts empty and valid', () => {
    const s = defaultState(TODAY);
    expect(s.cardsFile.cards).toEqual([]);
    expect(s.cardsFile.pointValuesCents).toEqual({ cash: 1 });
    expect(s.pendingReview).toEqual([]);
    expect(validateCardsFile(s.cardsFile).ok).toBe(true);
    expect(hasEnabledCards(s.cardsFile)).toBe(false);
  });

  it("David's six cards link silently, and a second run changes nothing", () => {
    const s = fixtureState();
    const m = migrateState(s, catalog, TODAY);
    expect(m.cardsFile!.cards.every((c) => c.catalogId === c.id && c.catalogRevision === 1 && c.catalogEdited === undefined)).toBe(true);
    expect(m.pendingReview).toBeUndefined();
    expect(cardsWithUpdates(m.cardsFile!, catalog)).toEqual([]);
    expect(migrateState({ ...s, ...m }, catalog, TODAY)).toEqual({});
  });

  it('older rules link and wait for Review; Use catalog rules and Keep mine clear it', () => {
    const s = fixtureState();
    const bce = s.cardsFile.cards.find((c) => c.id === 'amex-blue-cash-everyday')!;
    bce.rules = bce.rules.map((r) => (r.category === 'gas' ? { ...r, category: 'gas_ev' } : r));
    const aa = s.cardsFile.cards.find((c) => c.id === 'citi-aa-platinum')!;
    aa.rules = aa.rules.filter((r) => r.from === undefined);
    const m = migrateState(s, catalog, TODAY);
    expect(m.pendingReview).toEqual(['citi-aa-platinum', 'amex-blue-cash-everyday']);
    expect(m.cardsFile!.cards.filter((c) => c.catalogEdited).length).toBe(2);
    let w: Wallet = { cardsFile: m.cardsFile!, capState: {}, last4: {}, pendingReview: m.pendingReview! };
    expect(migrateState({ ...s, ...w }, catalog, TODAY)).toEqual({});
    w = applyCatalogTo(w, 'citi-aa-platinum', catalog);
    expect(w.pendingReview).toEqual(['amex-blue-cash-everyday']);
    expect(card(w, 'citi-aa-platinum')!.rules.some((r) => r.from === '2027-01-24')).toBe(true);
    w = keepMineFor(w, 'amex-blue-cash-everyday', catalog);
    expect(w.pendingReview).toEqual([]);
    expect(card(w, 'amex-blue-cash-everyday')!.rules.some((r) => r.category === 'gas_ev')).toBe(true);
  });

  it('per-site choices move to the category the merchant lists now know, inside the stored one; other gas_ev ones to gas', () => {
    const siteCategories = {
      'shell.com': 'gas_ev', 'cafe.com': 'restaurant', 'chargepoint.com': 'gas_ev', 'www.evgo.com': 'gas_ev',
      'costco.com': 'wholesale_club', 'amazon.com': 'us_online_retail', 'target.com': 'restaurant',
    } as const;
    const s = { ...fixtureState(), siteCategories };
    const m = migrateState(s, catalog, TODAY);
    expect(m.siteCategories).toEqual({
      'shell.com': 'gas', 'cafe.com': 'restaurant', 'chargepoint.com': 'ev_charging', 'www.evgo.com': 'ev_charging',
      'costco.com': 'costco', 'amazon.com': 'amazon', 'target.com': 'restaurant', // your own unrelated choice stays
    });
    expect(migrateState({ ...s, ...m }, catalog, TODAY).siteCategories).toBeUndefined();
    expect(migrateState({ ...fixtureState(), siteCategories: { 'cafe.com': 'restaurant' } }, catalog, TODAY).siteCategories).toBeUndefined();
  });

  it("an install from main: its stored Costco and United entries go, cards save again, and Costco Anywhere's rules apply", () => {
    const s = mainState();
    expect(validateCardsFile(s.cardsFile).errors.join()).toContain('"gas_ev" groups other categories');
    const m = migrateState(s, catalog, TODAY);
    expect('merchants' in m.cardsFile!).toBe(false);
    expect(validateCardsFile(m.cardsFile!).ok).toBe(true);
    expect(m.pendingReview).toEqual(['citi-aa-platinum', 'amex-blue-cash-everyday']); // main's gas_ev rules
    expect(migrateState({ ...s, ...m }, catalog, TODAY)).toEqual({});
    let w: Wallet = { cardsFile: m.cardsFile!, capState: {}, last4: {}, pendingReview: m.pendingReview! };
    w = addCard(w, entry('costco-anywhere-visa'), undefined, catalog, TODAY).wallet;
    const gold = structuredClone(card(w, 'amex-gold')!);
    gold.name = 'My Gold';
    expect(validateCardsFile(saveCard(w, gold, null, catalog).cardsFile).ok).toBe(true); // what the editor checks at Save
    const gas = recommend(w.cardsFile, merchants, { merchant: 'Costco Gasoline', channel: 'in_store', date: TODAY });
    expect(gas.category).toBe('costco_gas');
    expect(gas.ranked.find((r) => r.cardId === 'costco-anywhere-visa')?.rate).toBe(5);
    const store = recommend(w.cardsFile, merchants, { merchant: 'Costco', channel: 'in_store', date: TODAY });
    expect(store.category).toBe('costco');
    expect(store.ranked.find((r) => r.cardId === 'costco-anywhere-visa')?.rate).toBe(2);
  });

  it("an export from main imports: its old merchant entries go before the checks", () => {
    const r = importCardsJson(JSON.stringify(cardsMain));
    expect(r.ok, r.ok ? '' : r.errors.join()).toBe(true);
    expect('merchants' in r.value!).toBe(false);
    expect(importCardsJson('[1]').ok).toBe(false);
  });

  it('a fresh install knows Costco from merchants.json: Visa only in store, no Amex on costco.com', () => {
    let w = empty();
    for (const id of ['amex-gold', 'chase-freedom-unlimited']) w = addCard(w, entry(id), undefined, catalog, TODAY).wallet;
    expect(w.cardsFile.merchants).toBeUndefined();
    for (const [merchant, channel] of [['Costco', 'in_store'], ['costco.com', 'online']] as const) {
      const r = recommend(w.cardsFile, merchants, { merchant, channel, date: TODAY });
      expect(r.category, merchant).toBe('costco');
      expect(r.ranked.map((x) => x.cardId), merchant).toEqual(['chase-freedom-unlimited']);
    }
  });

  it("migrateMerchants keeps your own entries, moves a gas_ev one to gas, and changes nothing when there's nothing to do", () => {
    const mine = { match: 'costco', category: 'us_supermarket' as const };
    const file: CardsFile = { ...emptyCardsFile(TODAY), merchants: [mine, { match: 'my charger', category: 'gas_ev' }, { match: 'united.com', category: 'airline_united' }] };
    expect(migrateMerchants(file).merchants).toEqual([mine, { match: 'my charger', category: 'gas' }]);
    const clean: CardsFile = { ...emptyCardsFile(TODAY), merchants: [mine] };
    expect(migrateMerchants(clean)).toBe(clean);
  });

  it('a quarterly cap switch from an earlier quarter clears on load; a yearly one stays', () => {
    let w = empty();
    w = addCard(w, entry('bofa-customized-cash'), undefined, catalog, TODAY).wallet;
    const id = w.cardsFile.cards[0]!.id;
    const [sw] = capSwitches(w.cardsFile.cards[0]!);
    const capState = setCapSwitch({}, sw!, { reached: true }, TODAY);
    const s = { ...defaultState(TODAY), ...w, capState: { ...capState, 'amex-gold': { restaurant: { reached: true } } } };
    expect(migrateState(s, catalog, '2026-12-31').capState).toBeUndefined();
    const next = migrateState(s, catalog, '2027-01-01').capState!;
    expect(next[id]).toBeUndefined();
    expect(next['amex-gold']).toEqual({ restaurant: { reached: true } });
  });
});

// ---------- Storage: loadState and onInstalled ----------

function fakeStorage(initial: Record<string, unknown>) {
  const data: Record<string, unknown> = structuredClone(initial);
  const local = {
    get: vi.fn(async (keys: string | string[]) => Object.fromEntries((Array.isArray(keys) ? keys : [keys]).filter((k) => k in data).map((k) => [k, structuredClone(data[k])]))),
    set: vi.fn(async (patch: Record<string, unknown>) => void Object.assign(data, structuredClone(patch))),
    remove: vi.fn(async (keys: string[]) => keys.forEach((k) => delete data[k])),
    clear: vi.fn(async () => Object.keys(data).forEach((k) => delete data[k])),
  };
  vi.stubGlobal('chrome', { storage: { local } });
  return { data, local };
}

describe('stored state', () => {
  afterEach(() => vi.unstubAllGlobals());

  it('a new install stores an empty card file, so the next update keeps it empty', async () => {
    const { data } = fakeStorage({});
    await onInstalledState('install', TODAY);
    expect(data).toEqual({ cardsFile: emptyCardsFile(TODAY) });
    expect((await loadState(catalog, TODAY)).cardsFile.cards).toEqual([]);
    await chrome.storage.local.set({ settings: { paused: false, preferCashOnTie: false } });
    await onInstalledState('update', '2027-01-05');
    expect((data.cardsFile as CardsFile).cards).toEqual([]);
    await onInstalledState('chrome_update', '2027-01-06');
    expect((data.cardsFile as CardsFile).cards).toEqual([]);
  });

  it('clearing everything, cards too, leaves an empty card file that an update keeps empty', async () => {
    const { data } = fakeStorage({ cardsFile: linked().cardsFile, settings: { paused: true, preferCashOnTie: true }, last4: { 'amex-gold': '0001' } });
    await clearAllData(true, TODAY);
    expect(data).toEqual({ cardsFile: emptyCardsFile(TODAY) });
    await onInstalledState('update', TODAY);
    expect((data.cardsFile as CardsFile).cards).toEqual([]);
  });

  it('clearing data keeps the cards and their file', async () => {
    const file = linked().cardsFile;
    const { data } = fakeStorage({ cardsFile: file, settings: { paused: true, preferCashOnTie: true }, last4: { 'amex-gold': '0001' }, capState: { 'amex-gold': { restaurant: { reached: true } } } });
    await clearAllData(false);
    expect(data).toEqual({ cardsFile: file });
  });

  it('an update that never saved its cards keeps the six it was using, linked to the catalog', async () => {
    const { data } = fakeStorage({ settings: { paused: true, preferCashOnTie: true } });
    await onInstalledState('update');
    const file = data.cardsFile as CardsFile;
    expect(file.cards.map((c) => c.id)).toEqual(fixtureCardsFile().cards.map((c) => c.id));
    expect(file.cards.every((c) => c.catalogId === c.id)).toBe(true);
    expect(data.settings).toEqual({ paused: true, preferCashOnTie: true });
  });

  it('an update with saved cards keeps them, and their last digits move out of the rules', async () => {
    const mine = fixtureCardsFile();
    mine.cards = mine.cards.slice(0, 2);
    mine.cards[0]!.last4 = '0001';
    const { data } = fakeStorage({ cardsFile: mine, last4: { 'chase-sapphire-preferred': '0002' } });
    await onInstalledState('update');
    const file = data.cardsFile as CardsFile;
    expect(file.cards.map((c) => c.id)).toEqual(['amex-gold', 'chase-sapphire-preferred']);
    expect(JSON.stringify(file)).not.toContain('last4');
    expect(data.last4).toEqual({ 'amex-gold': '0001', 'chase-sapphire-preferred': '0002' });
  });

  it('drops a pendingReview entry that is not a string', async () => {
    fakeStorage({ cardsFile: linked().cardsFile, pendingReview: ['amex-gold', 7, null] });
    expect((await loadState(catalog, TODAY)).pendingReview).toEqual(['amex-gold']);
  });
});

// ---------- Add and Undo ----------

describe('add and undo', () => {
  it('adds Sapphire Reserve to an empty wallet: it answers for flights; Undo empties it again', () => {
    const { wallet, added } = addCard(empty(), entry('chase-sapphire-reserve'), undefined, catalog, TODAY);
    expect(added.card.id).toBe('chase-sapphire-reserve');
    expect(added.addedCurrencies).toEqual(['chase_ur']);
    expect(wallet.cardsFile.pointValuesCents.chase_ur).toBe(catalog.currencies.chase_ur!.defaultCents);
    expect(validateCardsFile(wallet.cardsFile).ok).toBe(true);
    expect(pick(wallet.cardsFile, 'airline_direct', TODAY)).toBe('chase-sapphire-reserve');
    const back = undoAdd({ ...wallet, last4: { 'chase-sapphire-reserve': '1234' } }, added);
    expect(back.cardsFile.cards).toEqual([]);
    expect(back.cardsFile.pointValuesCents).toEqual({ cash: 1 });
    expect(back.last4).toEqual({});
  });

  it('never overwrites a point value, and numbers a second copy', () => {
    const { wallet, added } = addCard(linked(), entry('chase-sapphire-preferred'), undefined, catalog, TODAY);
    expect(added.card.id).toBe('chase-sapphire-preferred-2');
    expect(added.addedCurrencies).toEqual([]);
    expect(wallet.cardsFile.pointValuesCents.chase_ur).toBe(2);
    const back = undoAdd(wallet, added);
    expect(back.cardsFile.pointValuesCents.chase_ur).toBe(2);
    expect(back.cardsFile.cards.length).toBe(6);
  });

  it('BofA Customized Cash takes an answer', () => {
    const bofa = entry('bofa-customized-cash');
    expect(bofa.options?.[0]?.default).toEqual(['gas']);
    const { added } = addCard(empty(), bofa, { choice: ['dining'] }, catalog, TODAY);
    expect(added.card.catalogChoices).toEqual({ choice: ['dining'] });
    expect(added.card.rules.some((r) => r.category === 'restaurant' && r.rate === 3)).toBe(true);
    expect(added.card.rules.some((r) => r.category === 'gas_ev')).toBe(false);
    expect(added.addedCurrencies).toEqual(['bofa_cash']);
  });

  it('Undo after the card is already gone changes nothing', () => {
    const { wallet, added } = addCard(empty(), entry('citi-double-cash'), undefined, catalog, TODAY);
    const removed = removeCards(wallet, [added.card.id]).wallet;
    expect(undoAdd(removed, added)).toBe(removed);
  });
});

// ---------- Remove and Undo ----------

describe('remove and undo', () => {
  it('restores position, cap switches, last digits and Review', () => {
    let w = linked();
    w = { ...w, capState: { 'amex-gold': { restaurant: { reached: true } } }, last4: { 'amex-gold': '0001' }, pendingReview: ['amex-gold'] };
    const before = structuredClone(w);
    const { wallet, removed } = removeCards(w, ['amex-gold']);
    expect(card(wallet, 'amex-gold')).toBeUndefined();
    expect(wallet.capState).toEqual({});
    expect(wallet.last4).toEqual({});
    expect(wallet.pendingReview).toEqual([]);
    expect(restoreCards(wallet, removed)).toEqual(before);
  });

  it('removing every card is allowed: an empty, valid file; Undo puts them back in order', () => {
    const w = linked();
    const order = w.cardsFile.cards.map((c) => c.id);
    const { wallet, removed } = removeCards(w, order);
    expect(wallet.cardsFile.cards).toEqual([]);
    expect(hasEnabledCards(wallet.cardsFile)).toBe(false);
    expect(validateCardsFile(wallet.cardsFile).ok).toBe(true);
    expect(restoreCards(wallet, removed).cardsFile.cards.map((c) => c.id)).toEqual(order);
  });

  it('Undo after the same card was added again keeps both, under different ids', () => {
    const { wallet, removed } = removeCards(linked(), ['chase-sapphire-preferred']);
    const again = addCard(wallet, entry('chase-sapphire-preferred'), undefined, catalog, TODAY).wallet;
    const back = restoreCards(again, removed);
    expect(back.cardsFile.cards.map((c) => c.id).filter((id) => id.startsWith('chase-sapphire-preferred')).sort()).toEqual([
      'chase-sapphire-preferred',
      'chase-sapphire-preferred-2',
    ]);
    expect(validateCardsFile(back.cardsFile).ok).toBe(true);
  });

  it('turning a card off and on', () => {
    const off = setEnabled(linked(), 'amex-gold', false);
    expect(card(off, 'amex-gold')!.enabled).toBe(false);
    expect('enabled' in card(setEnabled(off, 'amex-gold', true), 'amex-gold')!).toBe(false);
  });
});

// ---------- Edit, reset, update ----------

describe('edit, reset and update', () => {
  it('editing an earn field marks the card; nickname and digits are personal; reset keeps them', () => {
    let w = linked();
    const gold: Card = structuredClone(card(w, 'amex-gold')!);
    gold.name = 'My Gold';
    w = saveCard(w, gold, '12345', catalog);
    expect(card(w, 'amex-gold')!.catalogEdited).toBeUndefined();
    expect(w.last4['amex-gold']).toBe('12345');
    expect(JSON.stringify(w.cardsFile)).not.toContain('12345');
    gold.rules[0]!.rate = 5;
    w = saveCard(w, gold, '12345', catalog);
    expect(card(w, 'amex-gold')!.catalogEdited).toBe(true);
    w = applyCatalogTo(w, 'amex-gold', catalog);
    const reset = card(w, 'amex-gold')!;
    expect(reset.catalogEdited).toBeUndefined();
    expect(reset.rules.find((r) => r.category === 'restaurant')!.rate).toBe(4);
    expect(reset.name).toBe('My Gold');
    expect(w.last4['amex-gold']).toBe('12345');
    expect(saveCard(w, reset, null, catalog).last4['amex-gold']).toBeUndefined();
  });

  it('turning a card off from its row while its editor is open stays off after Save', () => {
    let w = linked();
    const opened = structuredClone(card(w, 'amex-gold')!);
    const draft = structuredClone(opened);
    draft.name = 'My Gold';
    w = setEnabled(w, 'amex-gold', false); // from the row, editor still open
    w = saveCard(w, draft, null, catalog, opened);
    expect(card(w, 'amex-gold')!.enabled).toBe(false);
    expect(card(w, 'amex-gold')!.name).toBe('My Gold');
    // "Use this card" changed in the editor wins.
    const off = structuredClone(card(w, 'amex-gold')!);
    const on = structuredClone(off);
    delete on.enabled;
    expect('enabled' in card(saveCard(w, on, null, catalog, off), 'amex-gold')!).toBe(false);
  });

  it("saving a rule with no cap drops its period and group, so a catalog card's cap can be removed", () => {
    let w = addCard(empty(), entry('amex-gold'), undefined, catalog, TODAY).wallet;
    const gold = structuredClone(w.cardsFile.cards[0]!);
    const rule = gold.rules.find((r) => r.category === 'restaurant')!;
    expect(rule.capPeriod).toBe('year');
    delete rule.capUsdPerYear; // the cap field left blank
    rule.capGroup = 'dining';
    w = saveCard(w, gold, null, catalog, w.cardsFile.cards[0]);
    const saved = card(w, gold.id)!.rules.find((r) => r.category === 'restaurant')!;
    expect(saved).not.toHaveProperty('capPeriod');
    expect(saved).not.toHaveProperty('capGroup');
    expect(validateCardsFile(w.cardsFile).errors).toEqual([]);
    expect(rule.capPeriod).toBe('year'); // the editor's draft is not changed
    // A cap that is there keeps its period and group.
    const bofa = addCard(empty(), entry('bofa-customized-cash'), undefined, catalog, TODAY).wallet;
    const quarterly = card(saveCard(bofa, bofa.cardsFile.cards[0]!, null, catalog), bofa.cardsFile.cards[0]!.id)!.rules.find((r) => r.capPeriod);
    expect(quarterly).toMatchObject({ capPeriod: 'quarter', capGroup: 'q', capUsdPerYear: 2500 });
  });

  it('importing your own export keeps Review flags, cap switches and digits for cards that are still there', () => {
    const s = fixtureState();
    const bce = s.cardsFile.cards.find((c) => c.id === 'amex-blue-cash-everyday')!;
    bce.rules = bce.rules.map((r) => (r.category === 'gas' ? { ...r, category: 'gas_ev' } : r));
    const m = migrateState(s, catalog, TODAY);
    const w: Wallet = {
      cardsFile: m.cardsFile!,
      capState: { 'amex-gold': { restaurant: { reached: true } }, gone: { gas: { reached: true } } },
      last4: { 'amex-gold': '0001', gone: '0002' },
      pendingReview: [...m.pendingReview!, 'gone'],
    };
    expect(w.pendingReview).toEqual(['amex-blue-cash-everyday', 'gone']);
    const exported = JSON.parse(exportCardsJson(w.cardsFile)) as CardsFile;
    const { wallet, differs } = importCards(w, exported, catalog);
    expect(differs).toBe(0); // already linked: nothing new differs
    expect(wallet.pendingReview).toEqual(['amex-blue-cash-everyday']);
    expect(wallet.capState).toEqual({ 'amex-gold': { restaurant: { reached: true } } });
    expect(wallet.last4).toEqual({ 'amex-gold': '0001' });
    // A file from before the catalog links on import; a card that differs waits for Review.
    const fresh = importCards({ ...w, pendingReview: [] }, structuredClone(cardsMain) as CardsFile, catalog);
    expect(fresh.differs).toBe(2);
    expect(fresh.wallet.pendingReview).toEqual(['citi-aa-platinum', 'amex-blue-cash-everyday']);
  });

  it('saving a custom card fills its point value from the catalog, and a card.last4 never reaches the file', () => {
    const custom = { ...newCustomCard(empty().cardsFile), currency: 'delta_skymiles', last4: '9999' };
    expect(custom.id).toBe('custom-card');
    const w = saveCard(empty(), custom, null, catalog);
    expect(w.cardsFile.pointValuesCents.delta_skymiles).toBe(catalog.currencies.delta_skymiles!.defaultCents);
    expect(card(w, 'custom-card')!.catalogEdited).toBeUndefined();
    expect(JSON.stringify(w)).not.toContain('9999');
    expect(validateCardsFile(w.cardsFile).ok).toBe(true);
    expect(newCustomCard(w.cardsFile).id).toBe('custom-card-2');
  });

  it('a bumped catalog revision: Update applies it and keeps caps; Keep mine stops the prompt', () => {
    const bumped: CatalogFile = structuredClone(catalog);
    const e = bumped.cards.find((x) => x.catalogId === 'amex-gold')!;
    e.revision = 2;
    e.card.rules[0]!.rate = 5;
    const w = { ...linked(), capState: { 'amex-gold': { restaurant: { reached: true } } } };
    expect(cardsWithUpdates(w.cardsFile, bumped).map((c) => c.id)).toEqual(['amex-gold']);
    expect(changeLines(card(w, 'amex-gold')!, instantiate(e), bumped, e, TODAY)).toEqual([
      'Restaurants and food delivery: 4x at restaurants, up to $50,000 a year → 5x at restaurants, up to $50,000 a year',
    ]);
    const updated = applyCatalogTo(w, 'amex-gold', bumped);
    expect(card(updated, 'amex-gold')!.catalogRevision).toBe(2);
    expect(card(updated, 'amex-gold')!.rules[0]!.rate).toBe(5);
    expect(updated.capState).toEqual(w.capState);
    expect(cardsWithUpdates(updated.cardsFile, bumped)).toEqual([]);
    const kept = keepMineFor(w, 'amex-gold', bumped);
    expect(card(kept, 'amex-gold')!.catalogRevision).toBe(2);
    expect(card(kept, 'amex-gold')!.catalogEdited).toBe(true);
    expect(card(kept, 'amex-gold')!.rules[0]!.rate).toBe(4);
    expect(cardsWithUpdates(kept.cardsFile, bumped)).toEqual([]);
  });
});

// ---------- Dated rules, quarters and caps ----------

describe('dates, quarters and caps', () => {
  it('Freedom Flex with Q1 2027 turned on is the grocery pick only from Jan 1 to Mar 31, 2027', () => {
    let w = linked();
    const { wallet, added } = addCard(w, entry('chase-freedom-flex'), undefined, catalog, TODAY);
    w = setQuarter(wallet, added.card.id, '2027-q1', true, catalog);
    const grocery = (d: string) => pick(w.cardsFile, 'us_supermarket', d);
    expect(grocery('2026-12-31')).toBe('amex-gold');
    expect(grocery('2027-01-01')).toBe(added.card.id);
    expect(grocery('2027-03-31')).toBe(added.card.id);
    expect(grocery('2027-04-01')).toBe('amex-gold');
    expect(card(w, added.card.id)!.catalogChoices).toEqual({ quarters: ['2027-q1'] });
    w = setQuarter(w, added.card.id, '2027-q1', false, catalog);
    expect(grocery('2027-01-01')).toBe('amex-gold');
    expect(card(w, added.card.id)!.catalogChoices).toBeUndefined();
  });

  it('turning a quarter off takes off its rules even after a newer revision changed them', () => {
    let w = linked();
    const { wallet, added } = addCard(w, entry('discover-it-cash-back'), undefined, catalog, TODAY);
    w = setQuarter(wallet, added.card.id, '2027-q1', true, catalog);
    const bumped: CatalogFile = structuredClone(catalog);
    const e = bumped.cards.find((x) => x.catalogId === 'discover-it-cash-back')!;
    e.revision = 2;
    e.quarters!.find((q) => q.id === '2027-q1')!.rules[0]!.usOnly = false;
    e.quarters!.find((q) => q.id === '2027-q1')!.rules[0]!.rate = 4;
    w = setQuarter(w, added.card.id, '2027-q1', false, bumped);
    expect(card(w, added.card.id)!.rules.filter((r) => r.from === '2027-01-01')).toEqual([]);
    const alone = { ...w.cardsFile, cards: [card(w, added.card.id)!] };
    expect(recommend(alone, null, { category: 'us_supermarket', channel: 'in_store', date: '2027-02-01' }, {}).rate).toBe(1);
  });

  it('Use catalog rules keeps a cap marked reached on the old gas_ev rule (PRD 6.8)', () => {
    const s = fixtureState();
    const bce = s.cardsFile.cards.find((c) => c.id === 'amex-blue-cash-everyday')!;
    bce.rules = bce.rules.map((r) => (r.category === 'gas' ? { ...r, category: 'gas_ev' } : r));
    const capState = { 'amex-blue-cash-everyday': { gas_ev: { reached: true } } };
    const m = migrateState({ ...s, capState }, catalog, TODAY);
    let w: Wallet = { cardsFile: m.cardsFile!, capState: m.capState ?? capState, last4: {}, pendingReview: m.pendingReview! };
    w = applyCatalogTo(w, 'amex-blue-cash-everyday', catalog);
    expect(w.capState).toEqual({ 'amex-blue-cash-everyday': { gas: { reached: true } } });
    const alone = { ...w.cardsFile, cards: [card(w, 'amex-blue-cash-everyday')!] };
    expect(recommend(alone, null, { category: 'gas', channel: 'in_store', date: TODAY }, { capState: w.capState }).rate).toBe(1);
  });

  it('an editor save that moves a capped rule to a child category keeps its cap switch', () => {
    const w0 = linked();
    const bce = structuredClone(card(w0, 'amex-blue-cash-everyday')!);
    const w: Wallet = { ...w0, capState: { 'amex-blue-cash-everyday': { gas: { reached: true } } } };
    const before = { ...bce, rules: bce.rules.map((r) => (r.category === 'gas' ? { ...r, category: 'gas_ev' as const } : r)) };
    const withOld = saveCard(w, before, null, catalog);
    expect(withOld.capState).toEqual({ 'amex-blue-cash-everyday': { gas_ev: { reached: true } } });
    const back = saveCard(withOld, bce, null, catalog);
    expect(back.capState).toEqual({ 'amex-blue-cash-everyday': { gas: { reached: true } } });
  });

  it("the popup's answers use today's date: a rule from Jan 24 counts from Jan 24", () => {
    const merchants = { version: 1 as const, updated: TODAY, merchants: [] };
    const psl = { rules: new Set<string>(), wildcards: new Set<string>(), exceptions: new Set<string>() };
    const dated: Card = { id: 'dated', name: 'Dated', network: 'visa', currency: 'cash', foreignFeePct: 0, baseRate: 1, rules: [{ category: 'streaming', rate: 10, from: '2027-01-24' }] };
    const s = { ...fixtureState(), siteCategories: { 'example.com': 'streaming' as const } };
    s.cardsFile.cards.push(dated);
    const on = (d: string) => decide(s, merchants, psl as never, { url: 'https://example.com/' }, d).recommendation.cardId;
    expect(on('2027-01-23')).toBe('chase-sapphire-preferred');
    expect(on('2027-01-24')).toBe('dated');
  });

  it('one switch per cap group covers every category in it; a quarterly switch clears next quarter', () => {
    const { wallet, added } = addCard(empty(), entry('bofa-customized-cash'), undefined, catalog, TODAY);
    const switches = capSwitches(added.card);
    expect(switches.length).toBe(1);
    const sw = switches[0]!;
    expect(new Set(sw.categories)).toEqual(new Set(['us_supermarket', 'wholesale_club', 'gas_ev']));
    let capState = setCapSwitch(wallet.capState, sw, { reached: true }, TODAY);
    expect(capState[added.card.id]).toEqual({ [sw.key]: { reached: true, period: '2026-Q4' } });
    for (const category of ['us_supermarket', 'wholesale_club', 'gas'] as const) {
      expect(recommend(wallet.cardsFile, null, { category, channel: 'in_store', date: TODAY }, { capState }).rate).toBe(1);
    }
    capState = rollCapPeriods(capState, wallet.cardsFile.cards, '2026-12-31');
    expect(capSwitchOn(capState, sw)).toBe(true);
    capState = rollCapPeriods(capState, wallet.cardsFile.cards, '2027-01-01');
    expect(capSwitchOn(capState, sw)).toBe(false);
    expect(capState).toEqual({});
  });
});

// ---------- Card faces ----------

describe('card faces', () => {
  it('uses the catalog colours under your nickname, and draws custom cards from their badge colour', () => {
    const w = linked();
    const gold = cardArt(card(w, 'amex-gold')!, catalog);
    expect([gold.color, gold.color2, gold.text]).toEqual(['#B8860B', '#E3C565', '#1A1A1A']);
    expect(gold.issuer).toBe('American Express');
    expect(artLabel(gold)).toBe('Amex Gold, American Express');
    expect(networkText(gold)).toBe('AMERICAN EXPRESS');
    expect(artLabel(entryArt(entry('chase-sapphire-reserve')))).toBe('Chase Sapphire Reserve, Visa');
    const base = { id: 'c', name: 'Mine', network: 'visa' as const, currency: 'cash', foreignFeePct: 0, baseRate: 1, rules: [] };
    const dark = cardArt({ ...base, color: '#000000' }, catalog);
    expect([dark.issuer, dark.text, dark.color2]).toEqual([null, '#FFFFFF', '#000000']);
    const light = cardArt({ ...base, color: '#F2F2F2' }, null);
    expect([light.text, light.color2]).toEqual(['#1A1A1A', '#A9A9A9']);
    expect(cardArt({ ...base, color: 'nope' }, null).color).toBe(CUSTOM_COLOR);
  });

  it('every catalog face has readable text: 3:1 or better on both colours', () => {
    for (const e of catalog.cards) {
      const fg = parseHex(e.art.text)!;
      for (const bg of [e.art.color, e.art.color2]) expect(contrast(parseHex(bg)!, fg), e.catalogId).toBeGreaterThanOrEqual(3);
    }
  });
});
