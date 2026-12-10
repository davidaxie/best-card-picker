// Seeded random parity corpus. The golden file has ~50 hand-picked cases; this
// adds a few hundred machine-made ones (random category, merchant spelling,
// foreign signals, accepted networks, point values, disabled cards and cap
// state, purchase dates) so the Swift port is compared with the TypeScript
// engine on combinations nobody thought to write down. The bundled cards are
// joined by the golden file's extra catalog cards (brand, dated-quarter, shared
// cap and bofa_cash rules), written into the corpus so Swift replays the same
// card list. Same seed, same file: rerun ios/scripts/ts-parity.sh after any
// engine or data change.
import { writeFileSync } from 'node:fs';
import { expect, test } from 'vitest';
import cardsJson from '../../../data/cards.json';
import merchantsJson from '../../../data/merchants.json';
import categoriesJson from '../../../data/categories.json';
import golden from '../../../data/golden_tests.json';
import { capKey, recommend } from '../../../src/engine';
import type { Card, CardsFile, EngineOptions, MerchantsFile, PurchaseContext } from '../../../src/engine';

const SEED = 20261203;
const COUNT = 400;

/** Every distinct extra card the golden file uses, in first-seen order. */
const extraCards: Card[] = [];
for (const c of golden.cases as { extraCards?: Card[] }[]) {
  for (const card of c.extraCards ?? []) if (!extraCards.some((x) => x.id === card.id)) extraCards.push(card);
}
const extraPointValues: Record<string, number> = { delta_skymiles: 1.1, hilton_honors: 0.5, bofa_cash: 1.25 };
const bundled = cardsJson as CardsFile;
const cards: CardsFile = {
  ...bundled,
  pointValuesCents: { ...bundled.pointValuesCents, ...extraPointValues },
  cards: [...bundled.cards, ...extraCards],
};
const merchants = merchantsJson as MerchantsFile;
/** Rule boundaries in the data plus ordinary, malformed and impossible dates. */
const DATES = ['2026-09-30', '2026-10-01', '2026-11-15', '2026-12-10', '2026-12-31', '2027-01-01', '2027-01-23', '2027-01-24', '2027-06-30', '2024-02-29', '2027-02-30', '2027-1-24', '', 'tomorrow'];

/** mulberry32: tiny, fast, and the same on every machine. */
function rng(seed: number) {
  let a = seed >>> 0;
  return () => {
    a = (a + 0x6d2b79f5) >>> 0;
    let t = a;
    t = Math.imul(t ^ (t >>> 15), t | 1);
    t ^= t + Math.imul(t ^ (t >>> 7), t | 61);
    return ((t ^ (t >>> 14)) >>> 0) / 4294967296;
  };
}

const rand = rng(SEED);
const chance = (p: number) => rand() < p;
const pick = <T>(xs: readonly T[]): T => xs[Math.floor(rand() * xs.length)]!;
const subset = <T>(xs: readonly T[]): T[] => xs.filter(() => chance(0.5));

const categories = categoriesJson.categories.map((c) => c.id);
const allMerchants = [...(cards.merchants ?? []), ...merchants.merchants];
const hosts = allMerchants.filter((m) => m.match.includes('.')).map((m) => m.match);
const brands = allMerchants.filter((m) => !m.match.includes('.')).map((m) => m.name ?? m.match);
const networks = ['visa', 'mastercard', 'amex', 'discover'] as const;
const currencies = Object.keys(cards.pointValuesCents);
const cardIds = cards.cards.map((c) => c.id);

function merchantSpelling(): string | undefined {
  const r = rand();
  if (r < 0.15) return undefined;
  if (r < 0.5) {
    const h = pick(hosts);
    return pick([
      h,
      h.toUpperCase(),
      `https://www.${h}/checkout?step=pay#card`,
      `http://${h}:8443/cart`,
      `${h}.`,
      `smile.${h}`,
      `  ${h}  `,
      `checkout.secure.${h}/x`,
    ]);
  }
  if (r < 0.85) {
    const b = pick(brands);
    return pick([
      b,
      b.toUpperCase(),
      `${b} #1234`,
      `${b} - Main St`,
      `  ${b}  `,
      b.replace(/'/g, '’'),
      b.replace(/ /g, '-'),
      `The ${b}`,
    ]);
  }
  return pick(['example.org', 'Corner Shop', '', 'localhost', 'a.b', 'foo bar.com', 'café.fr', 'Shell', 'cvs pharmacy', 'TARGET.COM/', '.com']);
}

function context(): PurchaseContext {
  const ctx: PurchaseContext = { channel: chance(0.5) ? 'online' : 'in_store' };
  if (chance(0.6)) ctx.category = pick(categories) as PurchaseContext['category'];
  const m = merchantSpelling();
  if (m !== undefined) ctx.merchant = m;
  if (chance(0.15)) ctx.foreign = chance(0.8);
  if (chance(0.25)) ctx.currency = pick(['USD', 'usd', 'GBP', 'EUR', 'jpy', 'CAD']);
  if (chance(0.2)) ctx.country = pick(['US', 'us', 'CA', 'GB', 'JP', 'DE']);
  if (chance(0.2)) ctx.acceptedNetworks = subset(networks);
  if (chance(0.15)) ctx.mayNotTakeAmex = chance(0.8);
  if (chance(0.7)) ctx.date = pick(DATES);
  return ctx;
}

function options(): EngineOptions | undefined {
  if (chance(0.35)) return undefined;
  const o: EngineOptions = {};
  if (chance(0.4)) o.preferCashOnTie = chance(0.5);
  if (chance(0.4)) {
    o.pointValuesCents = {};
    for (const c of subset(currencies)) o.pointValuesCents[c] = pick([0.5, 0.8, 1, 1.1, 1.2, 1.25, 1.45, 1.5, 1.7, 2, 2.2]);
  }
  if (chance(0.3)) o.disabledCards = subset(cardIds);
  if (chance(0.4)) {
    o.capState = {};
    for (const card of cards.cards) {
      for (const rule of card.rules) {
        if (rule.capUsdPerYear == null || !chance(0.4)) continue;
        const cap = rule.capUsdPerYear;
        const entry = pick([
          { reached: true },
          { reached: false },
          { usedUsd: Math.round(cap * pick([0, 0.5, 0.89, 0.9, 0.95, 0.999, 1, 1.2])) },
          { reached: false, usedUsd: cap },
        ]);
        (o.capState[card.id] ??= {})[capKey(rule)] = entry;
      }
    }
  }
  return o;
}

/** One corpus line: the input, options and the engine's full output. */
function entry(id: string, input: PurchaseContext, opts: EngineOptions | undefined): string {
  const r = recommend(cards, merchants, input, opts ?? {});
  return JSON.stringify({
    id,
    input,
    ...(opts ? { options: opts } : {}),
    cardId: r.cardId,
    rate: r.rate,
    centsPerDollar: r.centsPerDollar,
    basis: r.basis,
    category: r.category,
    foreign: r.foreign,
    reason: r.reason,
    runnerUp: r.runnerUp,
    warnings: r.warnings,
    merchantMatch: r.merchant?.match ?? null,
    ranked: r.ranked.map((s) => ({ cardId: s.cardId, rate: s.rate, centsPerDollar: s.centsPerDollar, basis: s.basis })),
  });
}

/**
 * Fixed purchases for branches the random draw almost never reaches: the bundled
 * cards' only verify rules start on 2027-01-24 and win only with Sapphire
 * Preferred off.
 */
const ANCHORS: [string, PurchaseContext, EngineOptions][] = [
  ['anchor-verify-rule', { category: 'rideshare_transit', channel: 'in_store', foreign: true, date: '2027-01-24' }, { disabledCards: ['chase-sapphire-preferred'] }],
];

test('dump TypeScript engine output for seeded random purchases', () => {
  const out: string[] = [];
  for (let i = 0; i < COUNT; i++) {
    const input = context();
    const opts = options();
    out.push(entry(`random-${String(i).padStart(3, '0')}`, input, opts));
  }
  for (const [id, input, opts] of ANCHORS) out.push(entry(id, input, opts));
  // The corpus should exercise every branch worth comparing.
  const parsed = out.map((l) => JSON.parse(l));
  expect(parsed.some((c) => c.foreign)).toBe(true);
  expect(parsed.some((c) => c.cardId === null)).toBe(true);
  expect(parsed.some((c) => c.basis === 'perk')).toBe(true);
  expect(parsed.some((c) => c.merchantMatch !== null)).toBe(true);
  expect(extraCards.length).toBeGreaterThanOrEqual(5);
  expect(parsed.some((c) => extraCards.some((x) => x.id === c.cardId))).toBe(true);
  expect(parsed.some((c) => c.reason.includes('cash back') && c.cardId === 'bofa-customized-cash')).toBe(true);
  // Warnings the bundled data can produce at all: verify_rule and verify_card only
  // fire while some rule or card in cards.json still carries a verify flag.
  const reachable = ['foreign_fees', 'may_not_take_amex', 'cap_near_limit', 'verify_merchant', 'no_accepted_card'];
  if (cards.cards.some((c) => c.rules.some((r) => r.verify))) reachable.push('verify_rule');
  for (const code of reachable) {
    expect(parsed.some((c) => c.warnings.some((w: { code: string }) => w.code === code)), code).toBe(true);
  }
  writeFileSync(
    'ios/Packages/BestCardEngine/Tests/BestCardEngineTests/Resources/ts_random_parity.json',
    `{"generatedFrom":"src/engine (TypeScript), ios/scripts/parity/random.test.ts","seed":${SEED},` +
      `"extraCards":${JSON.stringify(extraCards)},"extraPointValues":${JSON.stringify(extraPointValues)},"cases":[\n${out.join(',\n')}\n]}\n`,
  );
});
