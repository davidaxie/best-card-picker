// Small helpers shared by the service worker, popup and options page.
import { capSwitchOn, capSwitches, CATEGORY_INFO, categoryChain, categoryLabel, type CapSwitch, type CatalogFile, type CategoryInfo, isCashCurrency } from '../engine';
import { rateText as catalogRateText } from '../engine';
import type { Card, CardsFile, Category } from '../engine';
import { BUNDLED_CATALOG } from './catalog';
import type { Decision } from './decide';
import type { Settings, StoredState } from './state';

/** With no card on, every answer says this instead of "no accepted card" (PRD 6.10). Same text as the iPhone app. */
export const ADD_CARDS_MESSAGE = 'Add your cards to get answers.';
/** Same words as AppData.allCardsOffMessage on iPhone. */
export const ALL_CARDS_OFF_MESSAGE = 'All your cards are turned off. Turn one on to get answers.';

/** What to say with no card on: add one, or turn one on. */
export function noCardsMessage(file: CardsFile): string {
  return file.cards.length === 0 ? ADD_CARDS_MESSAGE : ALL_CARDS_OFF_MESSAGE;
}

export function hasEnabledCards(file: CardsFile): boolean {
  return file.cards.some((c) => c.enabled !== false);
}

/** Every category, for the rule editor (brand categories included). */
export const CATEGORY_OPTIONS: readonly CategoryInfo[] = CATEGORY_INFO;
/** Categories a purchase can be picked as (popup, per-site choice): hidden ones left out. */
export const PURCHASE_CATEGORY_OPTIONS: readonly CategoryInfo[] = CATEGORY_INFO.filter((c) => !c.hidden);

/**
 * The label for use mid-sentence: "It looks like restaurants and food delivery."
 * Names stay as written: a proper name marked in categories.json ("Delta Air
 * Lines", "Costco"), an acronym ("US supermarkets") or a two-word proper name
 * ("American Airlines", "Chase Travel portal"). Same rule as
 * Categories.inSentence in the iPhone app.
 */
export function categoryInSentence(c: Category): string {
  const label = categoryLabel(c);
  if (CATEGORY_INFO.find((x) => x.id === c)?.proper) return label;
  const [first = '', second = ''] = label.split(' ');
  const isAcronym = /^[A-Z]{2,}$/.test(first);
  const isProperName = /^[A-Z]/.test(second);
  if (first === '' || isAcronym || isProperName) return label;
  return label.charAt(0).toLowerCase() + label.slice(1);
}

/** Display names for reward currencies. Same table as Format.currencyNames in the iPhone app. */
export const CURRENCY_NAMES: Readonly<Record<string, string>> = {
  cash: 'Cash back',
  chase_ur: 'Chase Ultimate Rewards',
  amex_mr: 'Amex Membership Rewards',
  united_miles: 'United miles',
  aa_miles: 'American AAdvantage miles',
};

/**
 * "amex_mr" -> "Amex Membership Rewards points": the catalog's label, else
 * CURRENCY_NAMES, else the key as words ("citi_ty" -> "Citi ty"). Same as
 * Format.currency in the iPhone app.
 */
export function currencyLabel(key: string, catalog: CatalogFile | null = BUNDLED_CATALOG): string {
  const fromCatalog = catalog?.currencies[key]?.label;
  if (fromCatalog) return fromCatalog;
  const name = CURRENCY_NAMES[key];
  if (name) return name;
  const words = key.replaceAll('_', ' ');
  return words.charAt(0).toUpperCase() + words.slice(1);
}

/** A number typed into the card editor. Blank is NaN, not 0, so Save can refuse it. */
export function parseNumberInput(v: string): number {
  return v.trim() === '' ? NaN : Number(v);
}

/**
 * Save-time check for the card editor's required numbers. A blank foreign fee
 * must not save as 0%: abroad that would rank a fee card with the no-fee cards.
 * The iPhone editor's CardsValidator gives the same messages.
 */
export function blankNumberErrors(cards: Card[]): string[] {
  const out: string[] = [];
  for (const c of cards) {
    const name = c.name || c.id;
    if (!Number.isFinite(c.baseRate)) out.push(`${name}: enter a base rate.`);
    if (!Number.isFinite(c.foreignFeePct)) out.push(`${name}: enter a foreign fee, 0 if none.`);
  }
  return out;
}

export function rateText(card: Card, rate: number): string {
  return isCashCurrency(card.currency) ? `${rate}%` : `${rate}x`;
}

export interface CapToggle {
  cardId: string;
  /** The switch: its capGroup, else the capped category. */
  key: string;
  /** "Amex Gold restaurants and food delivery" */
  title: string;
  /** "$50k a year at 4x"; ", shared" when one cap covers several categories. */
  detail: string;
  reached: boolean;
}

const PERIOD_TEXT = { year: 'a year', quarter: 'a quarter', month: 'a month' } as const;

/** Cents with one decimal, halves rounded up: 1.25 -> "1.3", 8 -> "8.0". Same as Format.cents on the iPhone. */
export function centsText(x: number): string {
  return (Math.floor(x * 10 + 0.5) / 10).toFixed(1);
}

/** "a", "a and b", "a, b, and c". Same as Format.list on the iPhone. */
export function listText(items: readonly string[]): string {
  if (items.length <= 2) return items.join(' and ');
  return `${items.slice(0, -1).join(', ')}, and ${items[items.length - 1]}`;
}

/**
 * The "would be your pick" line (PRD 6.3). `othersOn`: another card is on;
 * `held`: the card is in My cards; `on`: and turned on. Same as Format.pickText.
 */
export function pickText(picks: readonly Category[], othersOn: boolean, held: boolean, on: boolean): string {
  if (!othersOn) return 'It would be your pick for everything until you add more cards.';
  if (!picks.length) return held ? "It isn't your pick for anything right now." : "It wouldn't change any of your picks.";
  const names = listText(picks.map((c) => categoryLabel(c)));
  return held && on ? `Your pick for: ${names}` : `With your cards, this would be your pick for: ${names}`;
}

/**
 * A cap switch in words, as CapToggles shows it on the iPhone. `withCard` puts
 * the card's badge code (else its name) first, for lists of every card's caps.
 */
export function capSwitchText(card: Card, sw: CapSwitch, withCard: boolean): { title: string; detail: string } {
  const list = listText(sw.categories.map(categoryInSentence));
  const rates: number[] = [];
  for (const r of sw.rules) if (!rates.includes(r.rate)) rates.push(r.rate);
  const rateWords = rates.sort((a, b) => b - a).map((r) => catalogRateText(r, card.currency)).join(' and ');
  return {
    title: withCard ? `${card.shortCode ?? card.name} ${list}` : list.charAt(0).toUpperCase() + list.slice(1),
    detail: `${fmtUsd(sw.capUsd)} ${PERIOD_TEXT[sw.period]} at ${rateWords}` + (sw.categories.length > 1 ? ', shared' : ''),
  };
}

/**
 * Cap switches of cards that are on, whose categories could set the rate for
 * this purchase category. With a date, only switches whose rules apply then.
 */
export function capTogglesFor(state: Pick<StoredState, 'cardsFile' | 'capState'>, category: Category, date?: string): CapToggle[] {
  const chain = categoryChain(category);
  const out: CapToggle[] = [];
  for (const card of state.cardsFile.cards) {
    if (card.enabled === false) continue;
    for (const sw of capSwitches(card, date)) {
      if (!sw.categories.some((c) => chain.includes(c))) continue;
      out.push({ cardId: card.id, key: sw.key, ...capSwitchText(card, sw, true), reached: capSwitchOn(state.capState, sw) });
    }
  }
  return out;
}

/** A switch's key as it goes into an element id ("group:q2027-1" -> "group-q2027-1"). */
export function capDomKey(sw: Pick<CapSwitch, 'key'>): string {
  return sw.key.replace(/[^A-Za-z0-9_-]/g, '-');
}

/** The switch a popup or options-page toggle names. */
export function findCapSwitch(file: CardsFile, cardId: string, key: string): CapSwitch | undefined {
  const card = file.cards.find((c) => c.id === cardId);
  return card ? capSwitches(card).find((sw) => sw.key === key) : undefined;
}

export function fmtUsd(n: number): string {
  return n >= 1000 && n % 1000 === 0 ? `$${n / 1000}k` : `$${n.toLocaleString('en-US')}`;
}

export interface PopupData {
  supported: boolean;
  /** No card is on: the popup says "Add your cards" (or "turn one on") and links to the catalog (or My cards). */
  noCards?: boolean;
  tabId?: number;
  decision?: Decision;
  settings: Settings;
  cardsFile: CardsFile;
  capToggles?: CapToggle[];
  savedCategory?: Category | null;
  isCheckout?: boolean | null;
  /** Saved last four digits by card id (extension pages only). */
  last4?: Record<string, string>;
  /** What the page's content script found in the site's saved-card list, if it ran. */
  saved?: { url: string; status: 'best' | 'runnerUp' | 'none' | 'noList'; cardId: string | null; found: number } | null;
  /** Best or runner-up has last four digits saved, so "Point to my card" can work. */
  canPoint?: boolean;
}
