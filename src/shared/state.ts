// Everything the extension stores. chrome.storage.local only (never sync).
import fixtureCards from '../../data/cards.json';
import bundledMerchants from '../../data/merchants.json';
import { categoryChain, linkCatalog, migrateMerchants, resolveMerchant, rollCapPeriods, type CatalogFile } from '../engine';
import type { CapState, CardsFile, Category, Merchant, MerchantsFile } from '../engine';
import { BUNDLED_CATALOG } from './catalog';

export interface Settings {
  /** Pause switch: no badge and no outline. */
  paused: boolean;
  /** PRD default: cash wins value ties. */
  preferCashOnTie: boolean;
}

export interface StoredState {
  cardsFile: CardsFile;
  /** Per-site category choice, keyed by registrable domain. */
  siteCategories: Record<string, Category>;
  /** Per-site foreign override, keyed by registrable domain. */
  siteForeign: Record<string, boolean>;
  capState: CapState;
  settings: Settings;
  /**
   * Optional last four digits per card id. Kept apart from cardsFile so the digits never ride along
   * in an export (unless the user ticks the box) or in anything that copies the rules file.
   */
  last4: Record<string, string>;
  /**
   * Cards whose stored rules differed from the catalog when they were linked:
   * they show "Your rules differ from the catalog. Review" (PRD 7.6).
   */
  pendingReview: string[];
}

export const DEFAULT_SETTINGS: Settings = { paused: false, preferCashOnTie: true };

/** Today in the device's time zone, YYYY-MM-DD: the date dated rules and cap periods use. */
export function todayString(d: Date = new Date()): string {
  const pad = (n: number) => String(n).padStart(2, '0');
  return `${d.getFullYear()}-${pad(d.getMonth() + 1)}-${pad(d.getDate())}`;
}

/** A fresh install: no cards yet (PRD Q2), and cash back worth 1 cent. */
export function emptyCardsFile(today: string = todayString()): CardsFile {
  return { version: 1, updated: today, pointValuesCents: { cash: 1 }, cards: [] };
}

/** David's six cards (data/cards.json): the golden-test fixture, and what installs from before the catalog used. */
export function fixtureCardsFile(): CardsFile {
  return JSON.parse(JSON.stringify(fixtureCards)) as CardsFile;
}

export function defaultState(today: string = todayString()): StoredState {
  return {
    cardsFile: emptyCardsFile(today),
    siteCategories: {},
    siteForeign: {},
    capState: {},
    settings: { ...DEFAULT_SETTINGS },
    last4: {},
    pendingReview: [],
  };
}

export const STATE_KEYS = ['cardsFile', 'siteCategories', 'siteForeign', 'capState', 'settings', 'last4', 'pendingReview'] as const;

/** Keys a migration may rewrite. */
type MigratedKeys = 'cardsFile' | 'siteCategories' | 'capState' | 'pendingReview';

const BUNDLED_MERCHANTS = (bundledMerchants as MerchantsFile).merchants;

/**
 * A remembered site category brought up to date, the same rule as
 * AppData.purchaseCategory for places on iPhone. An explicit category beats
 * the merchant's, so where the merchant lists now know the site under a
 * category inside the stored one, that one is used (costco.com on
 * "wholesale_club" becomes "costco", a charger on "gas_ev" becomes
 * "ev_charging"); rules on the stored category still apply through the parent
 * chain. Otherwise the stored category stays, except the old umbrella
 * "gas_ev", which becomes "gas".
 */
function siteCategory(stored: Category, known: Category | undefined): Category {
  if (known && known !== stored && categoryChain(known).includes(stored)) return known;
  return stored === 'gas_ev' ? 'gas' : stored;
}

/**
 * Brings stored data up to date with the catalog, the same steps as
 * AppData.migrate and the cap roll on the iPhone:
 * - the merchant entries every card file carried before the catalog go
 *   (merchants.json has them now; see migrateMerchants);
 * - cards from before the catalog link to their entry; one whose rules differ
 *   waits for Review;
 * - per-site choices come up to date (see siteCategory);
 * - quarterly and monthly cap switches from an earlier period clear.
 * Pure. Returns only the keys that changed.
 */
export function migrateState(
  state: StoredState,
  catalog: CatalogFile,
  today: string,
  merchants: Merchant[] = BUNDLED_MERCHANTS,
): Partial<Pick<StoredState, MigratedKeys>> {
  const out: Partial<Pick<StoredState, MigratedKeys>> = {};
  const fixed = migrateMerchants(state.cardsFile);
  const link = linkCatalog(fixed, catalog);
  const cardsFile = link.linked.length ? link.file : fixed;
  if (cardsFile !== state.cardsFile) out.cardsFile = cardsFile;
  const review = [...state.pendingReview];
  for (const l of link.linked) if (l.differs && !review.includes(l.cardId)) review.push(l.cardId);
  if (review.length !== state.pendingReview.length) out.pendingReview = review;
  const lists = [cardsFile.merchants ?? [], merchants];
  const sites = Object.entries(state.siteCategories).map(([site, c]) => [site, siteCategory(c, resolveMerchant(site, lists)?.category)] as const);
  if (sites.some(([site, c]) => c !== state.siteCategories[site])) out.siteCategories = Object.fromEntries(sites);
  const capState = rollCapPeriods(state.capState, cardsFile.cards, today);
  if (capState !== state.capState) out.capState = capState;
  return out;
}

/** 4 digits, or 5 (Amex shows a 5-digit ending on its own site). The key stays named last4. */
export const LAST4_RE = /^\d{4,5}$/;

export const LAST_DIGITS_TOO_LONG = "That's more than 5 digits. Enter only the last 4 or 5 digits, never the full card number.";
export const LAST_DIGITS_BAD = 'Last digits must be 4 or 5 digits (0-9), or empty.';
/** Same words as CardsValidator.nicknameCardNumber on iPhone. */
export const NICKNAME_CARD_NUMBER = 'That looks like a card number. Use a nickname such as "Gold"; card numbers are never stored.';

/**
 * The card editor's check on the last-digits field at Save. Blank means none.
 * Spaces, tabs and line breaks at either end are ignored; anything else must be
 * exactly 4 or 5 ASCII digits. Otherwise nothing is stored and the error shows,
 * so a pasted card number is never cut down to its first 5 digits.
 * CardsValidator.checkLastDigitsInput on iPhone gives the same answer
 * (ios/scripts/parity/last-digits.test.ts dumps these for the Swift tests).
 */
export function checkLastDigitsInput(v: string): { digits: string | null; error: string | null } {
  const t = v.replace(/^[ \t\r\n]+|[ \t\r\n]+$/g, '');
  if (t === '') return { digits: null, error: null };
  if (LAST4_RE.test(t)) return { digits: t, error: null };
  const digitCount = (t.match(/[0-9]/g) ?? []).length;
  return { digits: null, error: digitCount > 5 ? LAST_DIGITS_TOO_LONG : LAST_DIGITS_BAD };
}

/** Only well-formed entries survive: 4 or 5 digits, keyed by card id. */
export function cleanLast4(map: unknown): Record<string, string> {
  const out: Record<string, string> = {};
  if (!map || typeof map !== 'object') return out;
  for (const [id, v] of Object.entries(map as Record<string, unknown>)) if (typeof v === 'string' && LAST4_RE.test(v)) out[id] = v;
  return out;
}

/** Moves any card.last4 out of a cards file. Returns the stripped copy and the digits found. */
export function splitLast4(file: CardsFile): { cardsFile: CardsFile; last4: Record<string, string> } {
  const copy = JSON.parse(JSON.stringify(file)) as CardsFile;
  const last4: Record<string, string> = {};
  for (const c of copy.cards) {
    if (c.last4 !== undefined) {
      if (LAST4_RE.test(c.last4)) last4[c.id] = c.last4;
      delete c.last4;
    }
  }
  return { cardsFile: copy, last4 };
}

/** Reads everything, and saves any migration it needed (older last-digits storage, catalog links, cap periods). */
export async function loadState(catalog: CatalogFile = BUNDLED_CATALOG, today: string = todayString()): Promise<StoredState> {
  const raw = (await chrome.storage.local.get([...STATE_KEYS])) as Partial<StoredState>;
  const d = defaultState(today);
  let cardsFile = raw.cardsFile ?? d.cardsFile;
  let last4 = cleanLast4(raw.last4);
  if (cardsFile.cards.some((c) => c.last4 !== undefined)) {
    // Older builds kept the digits inside cardsFile. Move them out once.
    const split = splitLast4(cardsFile);
    cardsFile = split.cardsFile;
    last4 = { ...split.last4, ...last4 };
    await chrome.storage.local.set({ cardsFile, last4 });
  }
  const state: StoredState = {
    cardsFile,
    siteCategories: raw.siteCategories ?? {},
    siteForeign: raw.siteForeign ?? {},
    capState: raw.capState ?? {},
    settings: { paused: raw.settings?.paused ?? DEFAULT_SETTINGS.paused, preferCashOnTie: raw.settings?.preferCashOnTie ?? DEFAULT_SETTINGS.preferCashOnTie },
    last4,
    pendingReview: Array.isArray(raw.pendingReview) ? raw.pendingReview.filter((id) => typeof id === 'string') : [],
  };
  const migrated = migrateState(state, catalog, today);
  if (Object.keys(migrated).length) await chrome.storage.local.set(migrated);
  return { ...state, ...migrated };
}

/**
 * chrome.runtime.onInstalled. A new install stores an empty card file at once,
 * so a later update can tell it from a build before the catalog. Such a build
 * never saved its cards when they were the bundled six (data/cards.json), so an
 * update that finds no card file stores those six; loadState then links them
 * to the catalog.
 */
export async function onInstalledState(reason: string, today: string = todayString()): Promise<void> {
  const { cardsFile } = (await chrome.storage.local.get('cardsFile')) as { cardsFile?: CardsFile };
  if (!cardsFile) await chrome.storage.local.set({ cardsFile: reason === 'update' ? fixtureCardsFile() : emptyCardsFile(today) });
  await loadState(BUNDLED_CATALOG, today);
}

export async function saveState(patch: Partial<StoredState>): Promise<void> {
  await chrome.storage.local.set(patch);
}

/**
 * "Clear all data": per-site choices, cap toggles, settings and last digits.
 * Card rules are kept unless asked; clearing them leaves an empty card file,
 * so a later update doesn't bring back the bundled six.
 */
export async function clearAllData(includeCards: boolean, today: string = todayString()): Promise<void> {
  if (!includeCards) return chrome.storage.local.remove(['siteCategories', 'siteForeign', 'capState', 'settings', 'neverSites', 'last4']);
  await chrome.storage.local.clear();
  await chrome.storage.local.set({ cardsFile: emptyCardsFile(today) });
}
