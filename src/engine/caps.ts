// "Cap reached" switches. Scoring reads capState[cardId][capKey(rule)]: rules in
// a capGroup share one entry, keyed "group:<name>", and an ungrouped capped rule
// uses its category. These helpers give the front ends one switch per key,
// clear quarterly and monthly switches when the period rolls over, and keep the
// switches when a card's rules are replaced. The Swift port is
// BestCardEngine/Caps.swift.
import { categoryChain, ruleActive } from './recommend';
import type { CapEntry, CapPeriod, CapState, Card, Category, Rule } from './types';

export interface CapSwitch {
  cardId: string;
  /** The capState key: "group:<capGroup>", else the category of an ungrouped capped rule. */
  key: string;
  /** The categories of the rules it covers (for the switch's label). */
  categories: Category[];
  /** The rules it covers, in card order. */
  rules: Rule[];
  capUsd: number;
  period: CapPeriod;
}

/**
 * Where a capped rule's switch is stored. Two rotating quarters that share a
 * category have separate groups, so they never share an entry.
 */
export function capKey(rule: Pick<Rule, 'category' | 'capGroup'>): string {
  return rule.capGroup !== undefined ? `group:${rule.capGroup}` : rule.category;
}

/**
 * One switch per capGroup and per ungrouped capped category, in the order the
 * card lists them. With a date, only rules that apply on it count, so an ended
 * quarter's switch goes away and next quarter's waits.
 */
export function capSwitches(card: Card, date?: string): CapSwitch[] {
  const out: CapSwitch[] = [];
  for (const rule of card.rules) {
    if (rule.capUsdPerYear === undefined) continue;
    if (date !== undefined && !ruleActive(rule, date)) continue;
    const key = capKey(rule);
    let sw = out.find((s) => s.key === key);
    if (!sw) {
      sw = { cardId: card.id, key, categories: [], rules: [], capUsd: rule.capUsdPerYear, period: rule.capPeriod ?? 'year' };
      out.push(sw);
    }
    sw.rules.push(rule);
    if (!sw.categories.includes(rule.category)) sw.categories.push(rule.category);
  }
  return out;
}

/** The period a quarterly or monthly cap is in on this date: "2026-Q4", "2026-12". Null for yearly caps. */
export function capPeriodKey(period: CapPeriod, date: string): string | null {
  const year = date.slice(0, 4);
  const month = Number(date.slice(5, 7));
  if (period === 'quarter') return `${year}-Q${Math.floor((month - 1) / 3) + 1}`;
  if (period === 'month') return `${year}-${date.slice(5, 7)}`;
  return null;
}

/** The switch is on: marked reached, or the amount spent reached the cap. Same test the engine uses. */
export function capSwitchOn(capState: CapState, sw: CapSwitch): boolean {
  const entry = capState[sw.cardId]?.[sw.key];
  return entry?.reached === true || (entry?.usedUsd !== undefined && entry.usedUsd >= sw.capUsd);
}

/** Set a switch, stamped with the current quarter or month so it clears when the period ends. */
export function setCapSwitch(capState: CapState, sw: CapSwitch, patch: { reached?: boolean; usedUsd?: number | null }, date: string): CapState {
  const next: CapState = JSON.parse(JSON.stringify(capState)) as CapState;
  const forCard = (next[sw.cardId] ??= {});
  const entry: CapEntry = { ...(forCard[sw.key] ?? {}) };
  if (patch.reached !== undefined) entry.reached = patch.reached;
  if (patch.usedUsd === null) delete entry.usedUsd;
  else if (patch.usedUsd !== undefined) entry.usedUsd = patch.usedUsd;
  const key = capPeriodKey(sw.period, date);
  if (key !== null) entry.period = key;
  else delete entry.period;
  forCard[sw.key] = entry;
  return next;
}

/**
 * On launch: clear quarterly and monthly switches set in an earlier period (or
 * with no period recorded). Yearly switches stay; card years differ by person.
 * Returns the same object when nothing changed.
 */
export function rollCapPeriods(capState: CapState, cards: Card[], date: string): CapState {
  let next: CapState | null = null;
  for (const card of cards) {
    for (const sw of capSwitches(card)) {
      const key = capPeriodKey(sw.period, date);
      if (key === null) continue;
      const entry = (next ?? capState)[card.id]?.[sw.key];
      if (!entry || entry.period === key) continue;
      next ??= JSON.parse(JSON.stringify(capState)) as CapState;
      delete next[card.id]![sw.key];
      if (Object.keys(next[card.id]!).length === 0) delete next[card.id];
    }
  }
  return next ?? capState;
}

function related(a: CapSwitch, b: CapSwitch): boolean {
  return a.categories.some((x) => b.categories.some((y) => categoryChain(x).includes(y) || categoryChain(y).includes(x)));
}

/**
 * After a card's rules are replaced (Review, Update, Reset, an editor save):
 * keep its cap switches (PRD 6.8). A new switch keeps its own entry, else takes
 * the entry of an old switch that covered the same category, a parent or a
 * child (the old "gas_ev" cap becomes the "gas" one). Entries no rule uses any
 * more are dropped. Returns the same object when nothing changed.
 */
export function carryCapState(capState: CapState, before: Card, after: Card): CapState {
  const old = capState[before.id];
  if (!old) return capState;
  const oldSwitches = capSwitches(before).filter((sw) => old[sw.key] !== undefined);
  const kept: Record<string, CapEntry> = {};
  for (const sw of capSwitches(after)) {
    if (kept[sw.key]) continue;
    const from = old[sw.key] !== undefined ? sw.key : oldSwitches.find((o) => related(o, sw))?.key;
    if (from !== undefined) kept[sw.key] = { ...old[from]! };
  }
  const same = Object.keys(kept).length === Object.keys(old).length && Object.keys(kept).every((k) => JSON.stringify(kept[k]) === JSON.stringify(old[k]));
  if (before.id === after.id && same) return capState;
  const next: CapState = { ...capState };
  delete next[before.id];
  if (Object.keys(kept).length) next[after.id] = kept;
  return next;
}
