// Small helpers shared by the service worker, popup and options page.
import { CATEGORY_INFO, categoryLabel, type CategoryInfo, isCashCurrency } from '../engine';
import type { Card, CardsFile, Category } from '../engine';
import type { Decision } from './decide';
import type { Settings, StoredState } from './state';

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

/** "amex_mr" -> "Amex Membership Rewards". An unknown key reads as words: "citi_ty" -> "Citi ty". */
export function currencyLabel(key: string): string {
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
  cardName: string;
  category: Category;
  capUsd: number;
  reached: boolean;
  usedUsd: number | null;
}

/** Cap toggles for the capped rules that could apply to this category. */
export function capTogglesFor(state: Pick<StoredState, 'cardsFile' | 'capState'>, category: Category): CapToggle[] {
  const out: CapToggle[] = [];
  const cats: Category[] = category === 'airline_united' || category === 'airline_aa' ? [category, 'airline_direct'] : [category];
  for (const card of state.cardsFile.cards) {
    if (card.enabled === false) continue;
    for (const r of card.rules) {
      if (!cats.includes(r.category) || r.capUsdPerYear == null) continue;
      const entry = state.capState[card.id]?.[r.category];
      out.push({
        cardId: card.id,
        cardName: card.name,
        category: r.category,
        capUsd: r.capUsdPerYear,
        reached: entry?.reached === true || (entry?.usedUsd != null && entry.usedUsd >= r.capUsdPerYear),
        usedUsd: entry?.usedUsd ?? null,
      });
    }
  }
  return out;
}

export function fmtUsd(n: number): string {
  return n >= 1000 && n % 1000 === 0 ? `$${n / 1000}k` : `$${n.toLocaleString('en-US')}`;
}

export interface PopupData {
  supported: boolean;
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
