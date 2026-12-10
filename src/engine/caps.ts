// "Cap reached" switches. Scoring reads capState[cardId][category]; these helpers
// give the front ends one switch per cap (rules in a capGroup share one), write
// every category of that switch, and clear quarterly and monthly switches when
// the period rolls over. The Swift port is BestCardEngine/Caps.swift.
import type { CapEntry, CapPeriod, CapState, Card, Category, Rule } from './types';

export interface CapSwitch {
  cardId: string;
  /** The capGroup, else the category of an ungrouped capped rule. */
  key: string;
  /** Every category the switch writes. */
  categories: Category[];
  /** The rules it covers, in card order. */
  rules: Rule[];
  capUsd: number;
  period: CapPeriod;
}

/** One switch per capGroup and per ungrouped capped category, in the order the card lists them. */
export function capSwitches(card: Card): CapSwitch[] {
  const out: CapSwitch[] = [];
  for (const rule of card.rules) {
    if (rule.capUsdPerYear === undefined) continue;
    const key = rule.capGroup ?? rule.category;
    let sw = out.find((s) => s.key === key && (rule.capGroup !== undefined) === (s.rules[0]!.capGroup !== undefined));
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
  const entry = capState[sw.cardId]?.[sw.categories[0]!];
  return entry?.reached === true || (entry?.usedUsd !== undefined && entry.usedUsd >= sw.capUsd);
}

/**
 * Set a switch: the same entry goes to every category it covers, stamped with the
 * current quarter or month so it clears when the period ends.
 */
export function setCapSwitch(capState: CapState, sw: CapSwitch, patch: { reached?: boolean; usedUsd?: number | null }, date: string): CapState {
  const next: CapState = JSON.parse(JSON.stringify(capState)) as CapState;
  const forCard = (next[sw.cardId] ??= {});
  const base = forCard[sw.categories[0]!] ?? {};
  const entry: CapEntry = { ...base };
  if (patch.reached !== undefined) entry.reached = patch.reached;
  if (patch.usedUsd === null) delete entry.usedUsd;
  else if (patch.usedUsd !== undefined) entry.usedUsd = patch.usedUsd;
  const key = capPeriodKey(sw.period, date);
  if (key !== null) entry.period = key;
  else delete entry.period;
  for (const c of sw.categories) forCard[c] = { ...entry };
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
      for (const c of sw.categories) {
        const entry = (next ?? capState)[card.id]?.[c];
        if (!entry || entry.period === key) continue;
        next ??= JSON.parse(JSON.stringify(capState)) as CapState;
        delete next[card.id]![c];
        if (Object.keys(next[card.id]!).length === 0) delete next[card.id];
      }
    }
  }
  return next ?? capState;
}
