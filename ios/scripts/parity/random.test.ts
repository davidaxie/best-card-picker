// Seeded random parity corpus. The golden file has ~50 hand-picked cases; this
// adds a few hundred machine-made ones (random category, merchant spelling,
// foreign signals, accepted networks, point values, disabled cards and cap
// state) so the Swift port is compared with the TypeScript engine on
// combinations nobody thought to write down. Same seed, same file: rerun
// ios/scripts/ts-parity.sh after any engine or data change.
import { writeFileSync } from 'node:fs';
import { expect, test } from 'vitest';
import cardsJson from '../../../data/cards.json';
import merchantsJson from '../../../data/merchants.json';
import categoriesJson from '../../../data/categories.json';
import { recommend } from '../../../src/engine';
import type { CardsFile, EngineOptions, MerchantsFile, PurchaseContext } from '../../../src/engine';

const SEED = 20261203;
const COUNT = 400;

const cards = cardsJson as CardsFile;
const merchants = merchantsJson as MerchantsFile;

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
        (o.capState[card.id] ??= {})[rule.category] = entry;
      }
    }
  }
  return o;
}

test('dump TypeScript engine output for seeded random purchases', () => {
  const out: string[] = [];
  for (let i = 0; i < COUNT; i++) {
    const input = context();
    const opts = options();
    const r = recommend(cards, merchants, input, opts ?? {});
    out.push(
      JSON.stringify({
        id: `random-${String(i).padStart(3, '0')}`,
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
      }),
    );
  }
  // The corpus should exercise every branch worth comparing.
  const parsed = out.map((l) => JSON.parse(l));
  expect(parsed.some((c) => c.foreign)).toBe(true);
  expect(parsed.some((c) => c.cardId === null)).toBe(true);
  expect(parsed.some((c) => c.basis === 'perk')).toBe(true);
  expect(parsed.some((c) => c.merchantMatch !== null)).toBe(true);
  // Warnings the bundled data can produce at all: verify_rule and verify_card only
  // fire while some rule or card in cards.json still carries a verify flag.
  const reachable = ['foreign_fees', 'may_not_take_amex', 'cap_near_limit', 'verify_merchant', 'no_accepted_card'];
  if (cards.cards.some((c) => c.rules.some((r) => r.verify))) reachable.push('verify_rule');
  for (const code of reachable) {
    expect(parsed.some((c) => c.warnings.some((w: { code: string }) => w.code === code)), code).toBe(true);
  }
  writeFileSync(
    'ios/Packages/BestCardEngine/Tests/BestCardEngineTests/Resources/ts_random_parity.json',
    `{"generatedFrom":"src/engine (TypeScript), ios/scripts/parity/random.test.ts","seed":${SEED},"cases":[\n${out.join(',\n')}\n]}\n`,
  );
});
