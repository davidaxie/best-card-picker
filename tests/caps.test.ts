// "Cap reached" switches (src/engine/caps.ts): one switch per cap group, every
// category of the group written at once, quarterly and monthly switches cleared
// when the period ends.
import { describe, expect, it } from 'vitest';
import {
  capPeriodKey,
  capSwitches,
  capSwitchOn,
  instantiate,
  recommend,
  rollCapPeriods,
  setCapSwitch,
  type Card,
  type CapState,
  type CardsFile,
  type CatalogEntry,
  type CatalogFile,
} from '../src/engine';
import raw from './fixtures/catalog-fixture.json';

const catalog = raw as unknown as CatalogFile;
const entry = (id: string): CatalogEntry => catalog.cards.find((e) => e.catalogId === id)!;
const choiceCard: Card = { id: 'bank', ...instantiate(entry('test-choice')) };
const travelCard: Card = { id: 'travel', ...instantiate(entry('test-travel')) };
const rotatingCard: Card = { id: 'disc', ...instantiate(entry('test-rotating'), { quarters: ['2026-q4', '2027-q1'] }) };

describe('capSwitches', () => {
  it('gives a cap group one switch covering all its categories, in card order', () => {
    expect(capSwitches(choiceCard)).toEqual([
      {
        cardId: 'bank',
        key: 'q',
        categories: ['us_supermarket', 'wholesale_club', 'restaurant'],
        rules: choiceCard.rules,
        capUsd: 2500,
        period: 'quarter',
      },
    ]);
  });

  it('gives each ungrouped capped rule its own yearly switch and skips uncapped rules', () => {
    expect(capSwitches(travelCard).map((s) => [s.key, s.categories, s.capUsd, s.period])).toEqual([['us_supermarket', ['us_supermarket'], 25000, 'year']]);
  });

  it('keeps an ungrouped rule apart from a group with the same name', () => {
    const card: Card = {
      ...travelCard,
      rules: [
        { category: 'restaurant', rate: 3, capUsdPerYear: 1000, capGroup: 'restaurant' },
        { category: 'streaming', rate: 3, capUsdPerYear: 1000, capGroup: 'restaurant' },
        { category: 'restaurant', rate: 2, capUsdPerYear: 500, from: '2027-01-01' },
      ],
    };
    expect(capSwitches(card).map((s) => [s.key, s.categories, s.capUsd])).toEqual([
      ['restaurant', ['restaurant', 'streaming'], 1000],
      ['restaurant', ['restaurant'], 500],
    ]);
  });

  it('gives each rotating quarter its own switch', () => {
    expect(capSwitches(rotatingCard).map((s) => [s.key, s.categories])).toEqual([
      ['q2026-4', ['us_supermarket', 'restaurant']],
      ['q2027-1', ['streaming']],
    ]);
  });
});

describe('cap periods', () => {
  it('names the quarter or month a date is in', () => {
    expect(capPeriodKey('quarter', '2026-12-31')).toBe('2026-Q4');
    expect(capPeriodKey('quarter', '2027-01-01')).toBe('2027-Q1');
    expect(capPeriodKey('quarter', '2027-04-01')).toBe('2027-Q2');
    expect(capPeriodKey('month', '2027-03-15')).toBe('2027-03');
    expect(capPeriodKey('year', '2027-03-15')).toBeNull();
  });
});

describe('setting a switch', () => {
  const [sw] = capSwitches(choiceCard);

  it('writes every category of the group, stamped with the current quarter', () => {
    const state = setCapSwitch({}, sw!, { reached: true }, '2026-12-10');
    const e = { reached: true, period: '2026-Q4' };
    expect(state).toEqual({ bank: { us_supermarket: e, wholesale_club: e, restaurant: e } });
    expect(capSwitchOn(state, sw!)).toBe(true);
  });

  it('counts an amount spent at or over the cap as reached, and clears an amount with null', () => {
    const spent = setCapSwitch({}, sw!, { usedUsd: 2500 }, '2026-12-10');
    expect(capSwitchOn(spent, sw!)).toBe(true);
    expect(capSwitchOn(setCapSwitch({}, sw!, { usedUsd: 2499.99 }, '2026-12-10'), sw!)).toBe(false);
    const cleared = setCapSwitch(spent, sw!, { usedUsd: null }, '2026-12-10');
    expect(cleared.bank!.restaurant).toEqual({ period: '2026-Q4' });
    expect(capSwitchOn(cleared, sw!)).toBe(false);
  });

  it('records no period for a yearly cap, and leaves other cards alone', () => {
    const [yearly] = capSwitches(travelCard);
    const before: CapState = { other: { gas: { reached: true } } };
    const state = setCapSwitch(before, yearly!, { reached: true }, '2026-12-10');
    expect(state).toEqual({ other: { gas: { reached: true } }, travel: { us_supermarket: { reached: true } } });
    expect(before).toEqual({ other: { gas: { reached: true } } });
  });

  it('makes the engine skip the capped rate in every category of the group', () => {
    const file: CardsFile = { version: 1, updated: '2026-12-10', pointValuesCents: { bank_cash: 1, cash: 1 }, cards: [choiceCard] };
    const ctx = (category: 'restaurant' | 'wholesale_club') => ({ category, channel: 'in_store' as const, date: '2026-12-10' });
    expect(recommend(file, null, ctx('restaurant'), {}).rate).toBe(3);
    const capState = setCapSwitch({}, sw!, { reached: true }, '2026-12-10');
    expect(recommend(file, null, ctx('restaurant'), { capState }).rate).toBe(1);
    expect(recommend(file, null, ctx('wholesale_club'), { capState }).rate).toBe(1);
  });
});

describe('rolling over', () => {
  const cards = [choiceCard, travelCard];
  const set = (date: string) => {
    let s = setCapSwitch({}, capSwitches(choiceCard)[0]!, { reached: true }, date);
    s = setCapSwitch(s, capSwitches(travelCard)[0]!, { reached: true }, date);
    return s;
  };

  it('returns the same state while the quarter lasts', () => {
    const state = set('2026-10-01');
    expect(rollCapPeriods(state, cards, '2026-12-31')).toBe(state);
  });

  it('clears quarterly switches in a new quarter and keeps yearly ones', () => {
    const state = set('2026-12-31');
    expect(rollCapPeriods(state, cards, '2027-01-01')).toEqual({ travel: { us_supermarket: { reached: true } } });
    expect(state.bank).toBeDefined();
  });

  it('clears a quarterly switch saved without a period', () => {
    const state: CapState = { bank: { restaurant: { reached: true } } };
    expect(rollCapPeriods(state, cards, '2026-12-10')).toEqual({});
  });

  it('ignores switches for cards it was not given', () => {
    const state: CapState = { gone: { restaurant: { reached: true, period: '2020-Q1' } } };
    expect(rollCapPeriods(state, cards, '2026-12-10')).toBe(state);
  });
});
