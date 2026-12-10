// "Cap reached" switches (src/engine/caps.ts): one switch per cap group, stored
// once under "group:<name>", quarterly and monthly switches cleared when the
// period ends, and switches kept when a card's rules are replaced.
import { describe, expect, it } from 'vitest';
import {
  capKey,
  capPeriodKey,
  carryCapState,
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
        key: 'group:q',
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
      ['group:restaurant', ['restaurant', 'streaming'], 1000],
      ['restaurant', ['restaurant'], 500],
    ]);
    expect(card.rules.map(capKey)).toEqual(['group:restaurant', 'group:restaurant', 'restaurant']);
  });

  it('gives each rotating quarter its own switch', () => {
    expect(capSwitches(rotatingCard).map((s) => [s.key, s.categories])).toEqual([
      ['group:q2026-4', ['us_supermarket', 'restaurant']],
      ['group:q2027-1', ['streaming']],
    ]);
  });

  it('with a date, lists only switches whose rules apply that day', () => {
    expect(capSwitches(rotatingCard, '2026-12-31').map((s) => s.key)).toEqual(['group:q2026-4']);
    expect(capSwitches(rotatingCard, '2027-01-01').map((s) => s.key)).toEqual(['group:q2027-1']);
    expect(capSwitches(rotatingCard, '2027-04-01')).toEqual([]);
    expect(capSwitches(choiceCard, '2030-01-01').map((s) => s.key)).toEqual(['group:q']);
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

  it('stores one entry for the group, stamped with the current quarter', () => {
    const state = setCapSwitch({}, sw!, { reached: true }, '2026-12-10');
    expect(state).toEqual({ bank: { 'group:q': { reached: true, period: '2026-Q4' } } });
    expect(capSwitchOn(state, sw!)).toBe(true);
  });

  it('counts an amount spent at or over the cap as reached, and clears an amount with null', () => {
    const spent = setCapSwitch({}, sw!, { usedUsd: 2500 }, '2026-12-10');
    expect(capSwitchOn(spent, sw!)).toBe(true);
    expect(capSwitchOn(setCapSwitch({}, sw!, { usedUsd: 2499.99 }, '2026-12-10'), sw!)).toBe(false);
    const cleared = setCapSwitch(spent, sw!, { usedUsd: null }, '2026-12-10');
    expect(cleared.bank!['group:q']).toEqual({ period: '2026-Q4' });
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
    const state: CapState = { bank: { 'group:q': { reached: true } } };
    expect(rollCapPeriods(state, cards, '2026-12-10')).toEqual({});
  });

  it('ignores switches for cards it was not given', () => {
    const state: CapState = { gone: { restaurant: { reached: true, period: '2020-Q1' } } };
    expect(rollCapPeriods(state, cards, '2026-12-10')).toBe(state);
  });
});

describe('two rotating quarters that share a category', () => {
  // Freedom Flex style: Q4 and Q1 both pay 5% at US supermarkets, each with its own $1,500 cap.
  const flex: Card = {
    id: 'flex',
    name: 'Flex',
    network: 'mastercard',
    currency: 'chase_ur',
    foreignFeePct: 3,
    baseRate: 1,
    rules: [
      { category: 'us_supermarket', rate: 5, capUsdPerYear: 1500, capPeriod: 'quarter', capGroup: 'q2026-4', from: '2026-10-01', until: '2026-12-31' },
      { category: 'restaurant', rate: 5, capUsdPerYear: 1500, capPeriod: 'quarter', capGroup: 'q2026-4', from: '2026-10-01', until: '2026-12-31' },
      { category: 'us_supermarket', rate: 5, capUsdPerYear: 1500, capPeriod: 'quarter', capGroup: 'q2027-1', from: '2027-01-01', until: '2027-03-31' },
      { category: 'streaming', rate: 5, capUsdPerYear: 1500, capPeriod: 'quarter', capGroup: 'q2027-1', from: '2027-01-01', until: '2027-03-31' },
    ],
  };
  const file: CardsFile = { version: 1, updated: '2027-02-01', pointValuesCents: { chase_ur: 1 }, cards: [flex] };
  const rate = (category: 'us_supermarket' | 'streaming', capState: CapState, date = '2027-02-01') =>
    recommend(file, null, { category, channel: 'in_store', date }, { capState }).rate;
  const [q4, q1] = capSwitches(flex);

  it('keeps each quarter on its own switch', () => {
    const state = setCapSwitch({}, q1!, { reached: true }, '2027-02-01');
    expect(capSwitchOn(state, q1!)).toBe(true);
    expect(capSwitchOn(state, q4!)).toBe(false);
    expect(rate('us_supermarket', state)).toBe(1);
    expect(rate('streaming', state)).toBe(1);
  });

  it('clearing the old quarter leaves the current one reached', () => {
    let state = setCapSwitch({}, q1!, { reached: true }, '2027-02-01');
    state = setCapSwitch(state, q4!, { reached: false }, '2027-02-01');
    expect(capSwitchOn(state, q1!)).toBe(true);
    expect(rate('us_supermarket', state)).toBe(1);
  });

  it('marking Q4 reached in December leaves Q1 at 5% in January', () => {
    const state = setCapSwitch({}, q4!, { reached: true }, '2026-12-10');
    expect(capSwitchOn(state, q1!)).toBe(false);
    expect(rate('us_supermarket', state, '2027-01-02')).toBe(5);
  });

  it('shows only the current quarter in the switch list', () => {
    expect(capSwitches(flex, '2027-02-01').map((s) => s.key)).toEqual(['group:q2027-1']);
  });
});

describe('keeping switches when rules change', () => {
  const bce = (rules: Card['rules']): Card => ({ id: 'bce', name: 'Blue Cash Everyday', network: 'amex', currency: 'cash', foreignFeePct: 2.7, baseRate: 1, rules });
  const before = bce([
    { category: 'us_supermarket', rate: 3, capUsdPerYear: 6000 },
    { category: 'gas_ev', rate: 3, capUsdPerYear: 6000 },
  ]);
  const after = bce([
    { category: 'us_supermarket', rate: 3, capUsdPerYear: 6000 },
    { category: 'gas', rate: 3, capUsdPerYear: 6000 },
  ]);

  it('moves the old gas_ev cap to the gas rule that replaced it', () => {
    const state: CapState = { bce: { gas_ev: { reached: true } }, other: { gas: { reached: true } } };
    const next = carryCapState(state, before, after);
    expect(next).toEqual({ bce: { gas: { reached: true } }, other: { gas: { reached: true } } });
    const file: CardsFile = { version: 1, updated: '2026-12-10', pointValuesCents: { cash: 1 }, cards: [after] };
    expect(recommend(file, null, { category: 'gas', channel: 'in_store' }, { capState: next }).rate).toBe(1);
  });

  it('keeps a switch whose key is unchanged and drops one no rule uses', () => {
    const state: CapState = { bce: { us_supermarket: { usedUsd: 6100 }, streaming: { reached: true } } };
    expect(carryCapState(state, before, after)).toEqual({ bce: { us_supermarket: { usedUsd: 6100 } } });
  });

  it('keeps a group switch when a choice moves its rule to another category', () => {
    const moved: Card = { ...choiceCard, rules: choiceCard.rules.map((r) => (r.category === 'restaurant' ? { ...r, category: 'gas' } : r)) };
    const state = setCapSwitch({}, capSwitches(choiceCard)[0]!, { reached: true }, '2026-12-10');
    expect(carryCapState(state, choiceCard, moved)).toBe(state);
  });

  it('returns the same state when the card has no switches set', () => {
    const state: CapState = { other: { gas: { reached: true } } };
    expect(carryCapState(state, before, after)).toBe(state);
  });
});
