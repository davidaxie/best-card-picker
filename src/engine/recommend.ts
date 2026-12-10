import categoriesData from '../../data/categories.json';
import { resolveMerchant } from './merchant';
import { capKey } from './caps';
import type {
  Card,
  CardScore,
  CardsFile,
  Category,
  EngineOptions,
  EngineWarning,
  Merchant,
  MerchantsFile,
  Network,
  PurchaseContext,
  Recommendation,
  Rule,
} from './types';

/** One entry of data/categories.json. */
export interface CategoryInfo {
  id: Category;
  label: string;
  /** Reason text: "3x on Delta". */
  phrase: string;
  /** Rules on the parent apply when the card has none on this category. */
  parent?: Category;
  /** Not offered when picking what a purchase is (grid, popup, place category); still a rule category. */
  hidden?: boolean;
  /** The label is a proper name and keeps its capitals mid-sentence. */
  proper?: boolean;
}

export const CATEGORY_INFO: readonly CategoryInfo[] = categoriesData.categories as CategoryInfo[];
const INFO_BY_ID = new Map(CATEGORY_INFO.map((c) => [c.id, c]));

export function categoryLabel(c: Category): string {
  return INFO_BY_ID.get(c)?.label ?? c;
}
function categoryPhrase(c: Category): string {
  return INFO_BY_ID.get(c)?.phrase ?? `on ${c}`;
}

/** The category, then its parent, grandparent and so on (data/categories.json). */
export function categoryChain(c: Category): Category[] {
  const out: Category[] = [];
  for (let cur: Category | undefined = c; cur && !out.includes(cur); cur = INFO_BY_ID.get(cur)?.parent) out.push(cur);
  return out;
}

const PARENTS = new Set(CATEGORY_INFO.map((c) => c.parent).filter(Boolean));

/**
 * A hidden category with children (gas_ev): rules may use it to cover every
 * child, but a purchase or a merchant is always one of the children.
 */
export function isUmbrella(c: Category): boolean {
  return INFO_BY_ID.get(c)?.hidden === true && PARENTS.has(c);
}

const DATE_RE = /^(\d{4})-(\d{2})-(\d{2})$/;

/** A real calendar date written YYYY-MM-DD. Same check as Engine.isValidDate in Swift. */
export function isValidDate(s: unknown): s is string {
  if (typeof s !== 'string') return false;
  const m = DATE_RE.exec(s);
  if (!m) return false;
  const y = Number(m[1]);
  const mo = Number(m[2]);
  const d = Number(m[3]);
  if (mo < 1 || mo > 12 || d < 1) return false;
  const leap = (y % 4 === 0 && y % 100 !== 0) || y % 400 === 0;
  const days = [31, leap ? 29 : 28, 31, 30, 31, 30, 31, 31, 30, 31, 30, 31][mo - 1]!;
  return d <= days;
}

/**
 * Whether a rule applies on this date. An undated rule always does. A rule with
 * from or until needs a valid date with from <= date <= until (both inclusive);
 * without one it never applies, so a missing date can't switch terms early.
 */
export function ruleActive(rule: Rule, date: string | undefined): boolean {
  if (rule.from === undefined && rule.until === undefined) return true;
  if (!isValidDate(date)) return false;
  if (rule.from !== undefined && date < rule.from) return false;
  if (rule.until !== undefined && date > rule.until) return false;
  return true;
}

/** Round half away from zero to 4 decimals. The Swift port uses .toNearestOrAwayFromZero. */
export function round4(x: number): number {
  const r = (Math.sign(x) * Math.round(Math.abs(x) * 10000)) / 10000;
  return r === 0 ? 0 : r; // no -0
}

export function isForeign(ctx: PurchaseContext): boolean {
  if (ctx.foreign === true) return true;
  if (ctx.currency && ctx.currency.toUpperCase() !== 'USD') return true;
  if (ctx.country && ctx.country.toUpperCase() !== 'US') return true;
  return false;
}

/** A capped rule whose cap the user marked reached, or whose spending reached it. A rule without a cap never is. */
function capReached(cardId: string, rule: Rule, opts: EngineOptions): boolean {
  if (rule.capUsdPerYear == null) return false;
  const entry = opts.capState?.[cardId]?.[capKey(rule)];
  if (!entry) return false;
  if (entry.reached === true) return true;
  return entry.usedUsd != null && entry.usedUsd >= rule.capUsdPerYear;
}

function capNear(cardId: string, rule: Rule | null, opts: EngineOptions): boolean {
  if (!rule || rule.capUsdPerYear == null) return false;
  const used = opts.capState?.[cardId]?.[capKey(rule)]?.usedUsd;
  return used != null && used >= 0.9 * rule.capUsdPerYear && used < rule.capUsdPerYear;
}

/**
 * Pick the rule that sets this card's rate, or null for the base rate: the
 * highest eligible rule on the category, else on its parent, else on the
 * grandparent, and so on.
 */
export function selectRule(card: Card, category: Category, foreign: boolean, opts: EngineOptions, date?: string): Rule | null {
  const eligible = card.rules.filter((r) => !(r.usOnly && foreign) && !capReached(card.id, r, opts) && ruleActive(r, date));
  for (const cat of categoryChain(category)) {
    let best: Rule | null = null;
    for (const r of eligible) if (r.category === cat && (!best || r.rate > best.rate)) best = r;
    if (best) return best;
  }
  return null;
}

const PERIOD_WORD = { year: 'yearly', quarter: 'quarterly', month: 'monthly' } as const;

const NETWORK_RANK: Record<Network, number> = { visa: 0, mastercard: 0, discover: 1, amex: 2 };

function fmtCents(x: number): string {
  return String(Math.round(x * 100) / 100);
}
/** Cash back currencies show rates as percent: `cash` and any id ending in `_cash` (bofa_cash). */
export function isCashCurrency(currency: string): boolean {
  return currency === 'cash' || currency.endsWith('_cash');
}

function fmtRate(card: Card, rate: number): string {
  return isCashCurrency(card.currency) ? `${rate}% cash back` : `${rate}x`;
}

function reasonFor(card: Card, s: CardScore, category: Category, foreign: boolean): string {
  const value = `about ${fmtCents(s.centsPerDollar)} cents per dollar`;
  const fee = foreign && card.foreignFeePct > 0 ? ` after the ${card.foreignFeePct}% foreign fee` : '';
  if (s.basis === 'perk') {
    return `Perk pick: ${s.perkReason} (${fmtRate(card, s.rate)}, ${value}${fee})`;
  }
  if (s.basis === 'bonus') return `${fmtRate(card, s.rate)} ${categoryPhrase(category)}, ${value}${fee}`;
  return `${fmtRate(card, s.rate)} on everything else, ${value}${fee}`;
}

export function recommend(
  cardsFile: CardsFile,
  merchantsFile: MerchantsFile | null,
  ctx: PurchaseContext,
  opts: EngineOptions = {},
): Recommendation {
  const merchant: Merchant | null = resolveMerchant(ctx.merchant, [
    cardsFile.merchants ?? [],
    merchantsFile?.merchants ?? [],
  ]);
  const category: Category = ctx.category ?? merchant?.category ?? 'general';
  const foreign = isForeign(ctx);
  const preferCash = opts.preferCashOnTie ?? true;
  const pointValues = { ...cardsFile.pointValuesCents, ...(opts.pointValuesCents ?? {}) };
  const disabled = new Set(opts.disabledCards ?? []);
  const accepted: Network[] | undefined =
    ctx.acceptedNetworks ?? (ctx.channel === 'in_store' ? merchant?.inStoreNetworks : merchant?.onlineNetworks);

  const candidates = cardsFile.cards
    .map((card, index) => ({ card, index }))
    .filter(({ card }) => card.enabled !== false && !disabled.has(card.id))
    .filter(({ card }) => !accepted || accepted.includes(card.network));

  const scored = candidates.map(({ card, index }) => {
    const rule = selectRule(card, category, foreign, opts, ctx.date);
    const rate = rule ? Math.max(rule.rate, card.baseRate) : card.baseRate;
    const cents = round4(rate * (pointValues[card.currency] ?? 0) - (foreign ? card.foreignFeePct : 0));
    const perk = card.preferredFor?.find((p) => p.category === category) ?? null;
    const score: CardScore = {
      cardId: card.id,
      rate,
      centsPerDollar: cents,
      basis: perk ? 'perk' : rule && rule.rate > card.baseRate ? 'bonus' : 'base',
      appliedRule: rule,
      perkReason: perk?.reason ?? null,
    };
    return { card, index, score };
  });

  scored.sort((a, b) => {
    // Abroad, a card with a foreign fee never beats a no-fee card (PRD acceptance:
    // a GBP site never recommends Freedom Unlimited or Blue Cash Everyday). Its cents
    // still have the fee subtracted, and it can still win when only fee cards are accepted.
    if (foreign) {
      const fa = a.card.foreignFeePct > 0 ? 1 : 0;
      const fb = b.card.foreignFeePct > 0 ? 1 : 0;
      if (fa !== fb) return fa - fb;
    }
    const pa = a.score.basis === 'perk' ? 0 : 1;
    const pb = b.score.basis === 'perk' ? 0 : 1;
    if (pa !== pb) return pa - pb;
    if (a.score.centsPerDollar !== b.score.centsPerDollar) return b.score.centsPerDollar - a.score.centsPerDollar;
    const ca = isCashCurrency(a.card.currency) ? 0 : 1;
    const cb = isCashCurrency(b.card.currency) ? 0 : 1;
    if (ca !== cb) return preferCash ? ca - cb : cb - ca;
    const na = NETWORK_RANK[a.card.network];
    const nb = NETWORK_RANK[b.card.network];
    if (na !== nb) return na - nb;
    return a.index - b.index;
  });

  const warnings: EngineWarning[] = [];
  const add = (code: EngineWarning['code'], message: string) => warnings.push({ code, message });

  if (foreign) {
    const feeCards = candidates.map((c) => c.card).filter((c) => c.foreignFeePct > 0);
    const pick = scored[0]?.card;
    if (pick && pick.foreignFeePct > 0) {
      // Only fee cards are left (the no-fee ones are turned off or not accepted),
      // so don't tell the user to avoid the card we pick.
      add(
        'foreign_fees',
        `Foreign purchase: none of your no-fee cards can be used here, so ${pick.name} adds its ${pick.foreignFeePct}% fee.`,
      );
    } else if (feeCards.length) {
      add(
        'foreign_fees',
        `Foreign purchase: avoid ${feeCards.map((c) => `${c.name} (${c.foreignFeePct}% fee)`).join(', ')}.`,
      );
    }
  }

  const best = scored[0];
  if (!best) {
    add('no_accepted_card', 'None of your cards are accepted here.');
    return {
      cardId: null,
      rate: null,
      centsPerDollar: null,
      basis: null,
      category,
      foreign,
      reason: 'None of your cards are accepted here.',
      runnerUp: null,
      warnings,
      merchant,
      ranked: [],
    };
  }

  const { card, score } = best;
  if ((ctx.mayNotTakeAmex || merchant?.mayNotTakeAmex) && card.network === 'amex') {
    const alt = scored.find((s) => s.card.network !== 'amex');
    add('may_not_take_amex', `This site may not take Amex.${alt ? ` Backup: ${alt.card.name}.` : ''}`);
  }
  if (capNear(card.id, score.appliedRule, opts)) {
    const capped = score.appliedRule!;
    add('cap_near_limit', `${card.name} is near its $${capped.capUsdPerYear} ${PERIOD_WORD[capped.capPeriod ?? 'year']} cap ${categoryPhrase(category)}.`);
  }
  if (score.appliedRule?.verify) {
    add('verify_rule', `${card.name} ${fmtRate(card, score.appliedRule.rate)} ${categoryPhrase(score.appliedRule.category)} is marked verify. Check the issuer's terms.`);
  }
  if (card.verify?.includes('foreignFeePct') && foreign) {
    add('verify_card', `${card.name}'s ${card.foreignFeePct}% foreign fee is marked verify.`);
  }
  if (merchant?.verify) {
    add('verify_merchant', `${merchant.name ?? merchant.match}: ${merchant.note ?? 'category or card acceptance is marked verify.'}`);
  }

  const second = scored[1];
  return {
    cardId: card.id,
    rate: score.rate,
    centsPerDollar: score.centsPerDollar,
    basis: score.basis,
    category,
    foreign,
    reason: reasonFor(card, score, category, foreign),
    runnerUp: second ? { cardId: second.card.id, centsPerDollar: second.score.centsPerDollar } : null,
    warnings,
    merchant,
    ranked: scored.map((s) => s.score),
  };
}
