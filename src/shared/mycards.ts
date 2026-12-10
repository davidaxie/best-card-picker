// My cards in the extension: add from the catalog, remove with Undo, edit,
// update and review. Pure functions over the stored state; the options page
// saves what they return. The iPhone app does the same in
// CardPickerCore/MyCards.swift, so the two behave alike.
import {
  addFromCatalog,
  applyCatalog,
  carryCapState,
  findEntry,
  hasUpdate,
  keepMine,
  linkCatalog,
  markEdited,
  setQuarterActive,
  uniqueCardId,
  type CapEntry,
  type Card,
  type CardsFile,
  type CatalogEntry,
  type CatalogFile,
} from '../engine';
import { splitLast4, type StoredState } from './state';

/** The part of the stored state that My cards changes. */
export type Wallet = Pick<StoredState, 'cardsFile' | 'capState' | 'last4' | 'pendingReview'>;

export interface AddedCard {
  card: Card;
  /** Currencies that were missing and now use the catalog default (asked once in "Just got this card?"). */
  addedCurrencies: string[];
}

/** What Undo needs to put removed cards back. */
export interface RemovedCards {
  items: { card: Card; index: number; caps?: Record<string, CapEntry>; last4?: string; pendingReview: boolean }[];
}

function clone<T>(x: T): T {
  return JSON.parse(JSON.stringify(x)) as T;
}

function without<T>(map: Record<string, T>, keys: Iterable<string>): Record<string, T> {
  const out = { ...map };
  for (const k of keys) delete out[k];
  return out;
}

export function needsReview(w: Pick<Wallet, 'pendingReview'>, cardId: string): boolean {
  return w.pendingReview.includes(cardId);
}

function clearReview(w: Wallet, cardId: string): Wallet {
  return w.pendingReview.includes(cardId) ? { ...w, pendingReview: w.pendingReview.filter((id) => id !== cardId) } : w;
}

function withCard(w: Wallet, id: string, f: (card: Card) => Card): Wallet {
  const i = w.cardsFile.cards.findIndex((c) => c.id === id);
  if (i < 0) return w;
  const cards = [...w.cardsFile.cards];
  cards[i] = f(cards[i]!);
  return { ...w, cardsFile: { ...w.cardsFile, cards } };
}

/** A currency without a point value gets the catalog default. A value already there is never changed. */
function fillPointValue(file: CardsFile, currency: string, catalog: CatalogFile | null): CardsFile {
  if (currency in file.pointValuesCents) return file;
  return { ...file, pointValuesCents: { ...file.pointValuesCents, [currency]: catalog?.currencies[currency]?.defaultCents ?? 1 } };
}

// ---------- Add, remove, Undo ----------

/** Add a catalog card at the end (PRD 6.4). */
export function addCard(w: Wallet, entry: CatalogEntry, choices: Record<string, string[]> | undefined, catalog: CatalogFile, today: string): { wallet: Wallet; added: AddedCard } {
  const r = addFromCatalog(w.cardsFile, catalog, entry, choices, today);
  return { wallet: { ...w, cardsFile: r.file }, added: { card: r.card, addedCurrencies: r.addedCurrencies } };
}

/** Undo for Add: the card goes, with its caps, last digits and any currency only it used. */
export function undoAdd(w: Wallet, added: AddedCard): Wallet {
  if (!w.cardsFile.cards.some((c) => c.id === added.card.id)) return w;
  const cards = w.cardsFile.cards.filter((c) => c.id !== added.card.id);
  const unused = added.addedCurrencies.filter((cur) => !cards.some((c) => c.currency === cur));
  return clearReview(
    {
      ...w,
      cardsFile: { ...w.cardsFile, cards, pointValuesCents: without(w.cardsFile.pointValuesCents, unused) },
      capState: without(w.capState, [added.card.id]),
      last4: without(w.last4, [added.card.id]),
    },
    added.card.id,
  );
}

/**
 * Remove cards now (PRD 6.6). Their cap switches and last digits leave storage
 * too; RemovedCards keeps them in memory until the Undo window ends. Point
 * values stay.
 */
export function removeCards(w: Wallet, ids: readonly string[]): { wallet: Wallet; removed: RemovedCards } {
  const items: RemovedCards['items'] = [];
  w.cardsFile.cards.forEach((card, index) => {
    if (!ids.includes(card.id)) return;
    const item: RemovedCards['items'][number] = { card: clone(card), index, pendingReview: needsReview(w, card.id) };
    if (w.capState[card.id]) item.caps = clone(w.capState[card.id]!);
    if (w.last4[card.id]) item.last4 = w.last4[card.id];
    items.push(item);
  });
  const gone = items.map((i) => i.card.id);
  return {
    wallet: {
      cardsFile: { ...w.cardsFile, cards: w.cardsFile.cards.filter((c) => !gone.includes(c.id)) },
      capState: without(w.capState, gone),
      last4: without(w.last4, gone),
      pendingReview: w.pendingReview.filter((id) => !gone.includes(id)),
    },
    removed: { items },
  };
}

/**
 * Undo for Remove: each card back at its old position with its cap switches,
 * last digits and Review flag. A card added since under the same id keeps it;
 * the restored card gets the next free id.
 */
export function restoreCards(w: Wallet, removed: RemovedCards): Wallet {
  let next: Wallet = { ...w, cardsFile: { ...w.cardsFile, cards: [...w.cardsFile.cards] }, capState: { ...w.capState }, last4: { ...w.last4 }, pendingReview: [...w.pendingReview] };
  for (const item of [...removed.items].sort((a, b) => a.index - b.index)) {
    const card = clone(item.card);
    const taken = next.cardsFile.cards.map((c) => c.id);
    if (taken.includes(card.id)) card.id = uniqueCardId(card.id, taken);
    next.cardsFile.cards.splice(Math.min(item.index, next.cardsFile.cards.length), 0, card);
    if (item.caps) next.capState[card.id] = clone(item.caps);
    if (item.last4) next.last4[card.id] = item.last4;
    if (item.pendingReview && !next.pendingReview.includes(card.id)) next.pendingReview.push(card.id);
  }
  return next;
}

/** Turn a card off or on. Off is stored as enabled: false; on leaves the field out. */
export function setEnabled(w: Wallet, id: string, on: boolean): Wallet {
  return withCard(w, id, (c) => {
    const out = { ...c };
    if (on) delete out.enabled;
    else out.enabled = false;
    return out;
  });
}

// ---------- Edit, update, review ----------

/**
 * Save from the card editor. A catalog card whose earn fields changed is
 * marked "Edited by you" (PRD 6.7); a new card is added at the end. `last4`
 * replaces the card's saved digits (null clears them). A currency without a
 * point value gets the catalog default. A rule without a cap loses its cap
 * period and group. `opened` is the card as the editor
 * opened it: Turn off or on from the card's row while the editor is open
 * stays, unless "Use this card" was changed in the editor too.
 */
export function saveCard(w: Wallet, card: Card, last4: string | null, catalog: CatalogFile | null, opened?: Card): Wallet {
  const i = w.cardsFile.cards.findIndex((c) => c.id === card.id);
  const saved = clone(card);
  delete saved.last4;
  // A cap period or group without an amount fails the validator. The editor
  // keeps them while the amount is cleared to be retyped, so a quarterly cap
  // stays quarterly; they go here, at Save, as AppData.save does on iPhone.
  for (const r of saved.rules) {
    if (r.capUsdPerYear !== undefined) continue;
    delete r.capPeriod;
    delete r.capGroup;
  }
  const stored = w.cardsFile.cards[i];
  if (stored && opened && (saved.enabled !== false) === (opened.enabled !== false)) {
    if (stored.enabled === false) saved.enabled = false;
    else delete saved.enabled;
  }
  const cards = [...w.cardsFile.cards];
  const capState = i >= 0 ? carryCapState(w.capState, cards[i]!, saved) : w.capState;
  if (i >= 0) cards[i] = markEdited(cards[i]!, saved);
  else cards.push(saved);
  const last4Map = last4 ? { ...w.last4, [card.id]: last4 } : without(w.last4, [card.id]);
  return { ...w, cardsFile: fillPointValue({ ...w.cardsFile, cards }, card.currency, catalog), capState, last4: last4Map };
}

/**
 * Update card, Reset to catalog rules, or Use catalog rules after Review: the
 * catalog's earn fields with the saved (or given) answers. Nickname, badge,
 * colour, last digits, on/off and cap switches stay.
 */
export function applyCatalogTo(w: Wallet, id: string, catalog: CatalogFile, choices?: Record<string, string[]>): Wallet {
  const card = w.cardsFile.cards.find((c) => c.id === id);
  const entry = card ? findEntry(catalog, card.catalogId) : undefined;
  if (!card || !entry) return w;
  const updated = applyCatalog(card, entry, choices ?? card.catalogChoices);
  const next = { ...withCard(w, id, () => updated), capState: carryCapState(w.capState, card, updated) };
  return clearReview({ ...next, cardsFile: fillPointValue(next.cardsFile, updated.currency, catalog) }, id);
}

/**
 * Replace the card rules with an imported cards.json that passed validation,
 * as AppModel.importCards does on iPhone. Last digits in the file move to
 * their own storage. Cap switches, saved digits and Review flags stay for card
 * ids that still exist, and a card the import links to the catalog with
 * different rules waits for Review too. `differs` counts those new links.
 */
export function importCards(w: Wallet, file: CardsFile, catalog: CatalogFile): { wallet: Wallet; differs: number } {
  const split = splitLast4(file);
  const link = linkCatalog(split.cardsFile, catalog);
  const ids = new Set(link.file.cards.map((c) => c.id));
  const kept = <T>(map: Record<string, T>): Record<string, T> => Object.fromEntries(Object.entries(map).filter(([id]) => ids.has(id)));
  const pendingReview = w.pendingReview.filter((id) => ids.has(id));
  const differs = link.linked.filter((l) => l.differs).map((l) => l.cardId);
  for (const id of differs) if (!pendingReview.includes(id)) pendingReview.push(id);
  return {
    wallet: { cardsFile: link.file, capState: kept(w.capState), last4: kept({ ...w.last4, ...split.last4 }), pendingReview },
    differs: differs.length,
  };
}

/** Keep mine: no prompt until the catalog's next revision. */
export function keepMineFor(w: Wallet, id: string, catalog: CatalogFile): Wallet {
  const card = w.cardsFile.cards.find((c) => c.id === id);
  const entry = card ? findEntry(catalog, card.catalogId) : undefined;
  if (!card || !entry) return w;
  return clearReview(withCard(w, id, (c) => keepMine(c, entry)), id);
}

/** Turn a rotating quarter's bonus rules on or off. */
export function setQuarter(w: Wallet, id: string, quarterId: string, on: boolean, catalog: CatalogFile): Wallet {
  const card = w.cardsFile.cards.find((c) => c.id === id);
  const entry = card ? findEntry(catalog, card.catalogId) : undefined;
  if (!card || !entry) return w;
  return withCard(w, id, (c) => setQuarterActive(c, entry, quarterId, on));
}

/** Cards whose catalog entry has a newer revision. */
export function cardsWithUpdates(file: CardsFile, catalog: CatalogFile): Card[] {
  return file.cards.filter((c) => hasUpdate(c, catalog));
}

/** A blank custom card ("Can't find your card?"), with an id no other card has. */
export function newCustomCard(file: CardsFile): Card {
  const n = file.cards.length + 1;
  const id = uniqueCardId('custom-card', file.cards.map((c) => c.id));
  const currency = 'cash' in file.pointValuesCents ? 'cash' : (Object.keys(file.pointValuesCents)[0] ?? 'cash');
  return { id, name: `New card ${n}`, network: 'visa', currency, foreignFeePct: 0, baseRate: 1, rules: [] };
}
