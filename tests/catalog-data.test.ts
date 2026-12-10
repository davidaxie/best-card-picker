// Checks on the bundled card catalog (data/catalog.json). CATALOG_PATH points
// the suite at another copy while one is being written.
import { readFileSync } from 'node:fs';
import Ajv2020 from 'ajv/dist/2020';
import { describe, expect, it } from 'vitest';
import {
  addFromCatalog,
  categoryChain,
  choiceCombinations,
  instantiate,
  isStale,
  linkCatalog,
  recommend,
  searchCatalog,
  validateCatalogFile,
  type Basis,
  type CapState,
  type CardsFile,
  type CatalogFile,
  type PurchaseContext,
} from '../src/engine';
import fixture from '../data/cards.json';
import handChecked from '../data/catalog_tests.json';
import cardsSchema from '../data/cards.schema.json';
import catalogSchema from '../data/catalog.schema.json';
import catalogFixture from './fixtures/catalog-fixture.json';
import { CARD_NUMBER_RE } from '../src/engine/validate';

const path = process.env.CATALOG_PATH ?? new URL('../data/catalog.json', import.meta.url).pathname;
const raw: unknown = JSON.parse(readFileSync(path, 'utf8'));
const catalog = raw as CatalogFile;

/** Every key and string value, with its path. */
function strings(v: unknown, at = ''): [string, string][] {
  if (typeof v === 'string') return [[at, v]];
  if (Array.isArray(v)) return v.flatMap((x, i) => strings(x, `${at}[${i}]`));
  if (v && typeof v === 'object') return Object.entries(v).flatMap(([k, x]) => [[`${at}.${k} (key)`, k] as [string, string], ...strings(x, `${at}.${k}`)]);
  return [];
}

/** WCAG 2 contrast ratio of two #RRGGBB colours. */
function contrast(a: string, b: string): number {
  const lum = (hex: string) => {
    const [r, g, bl] = [1, 3, 5].map((i) => {
      const c = parseInt(hex.slice(i, i + 2), 16) / 255;
      return c <= 0.03928 ? c / 12.92 : ((c + 0.055) / 1.055) ** 2.4;
    }) as [number, number, number];
    return 0.2126 * r + 0.7152 * g + 0.0722 * bl;
  };
  const [hi, lo] = [lum(a), lum(b)].sort((x, y) => y - x) as [number, number];
  return (hi + 0.05) / (lo + 0.05);
}

/** Mirrors `CardsValidator.containsCardNumber` in the Swift package. */
function twelveDigitRun(text: string): boolean {
  let digits = 0;
  for (const ch of text) {
    if (ch >= '0' && ch <= '9') {
      if (++digits >= 12) return true;
    } else if (ch !== ' ' && ch !== '-') digits = 0;
  }
  return false;
}

describe('data/catalog.json', () => {
  it('passes the catalog validator, every option combination included', () => {
    const r = validateCatalogFile(raw);
    expect(r.errors).toEqual([]);
    expect(r.ok).toBe(true);
  });

  it('passes the JSON Schema, and so does the test fixture', () => {
    const ajv = new Ajv2020({ allErrors: true });
    ajv.addSchema(cardsSchema);
    const check = ajv.compile(catalogSchema);
    expect(check(raw), JSON.stringify(check.errors)).toBe(true);
    expect(check(catalogFixture), JSON.stringify(check.errors)).toBe(true);
    const bad = JSON.parse(JSON.stringify(catalogFixture)) as { cards: Record<string, any>[] };
    bad.cards[3]!.quarters[0].rules[0].from = '2026-10-01';
    bad.cards[1]!.options[0].id = 'quarters';
    bad.cards[0]!.bonus = 'x';
    expect(check(bad)).toBe(false);
    expect(check.errors!.map((e) => e.instancePath).sort()).toEqual(
      expect.arrayContaining(['/cards/0', '/cards/1/options/0/id', '/cards/3/quarters/0/rules/0']),
    );
  });

  it('holds no card number anywhere: every key and string is checked', () => {
    const all = strings(raw);
    expect(all.length).toBeGreaterThan(1000);
    const hits = all.filter(([, s]) => CARD_NUMBER_RE.test(s));
    expect(hits).toEqual([]);
    // The iPhone's stricter rule: 12 digits in a row, spaces and dashes skipped.
    expect(all.filter(([, s]) => twelveDigitRun(s))).toEqual([]);
  });

  it('has 56 personal cards with unique names', () => {
    expect(catalog.cards).toHaveLength(56);
    const names = catalog.cards.map((e) => e.card.name);
    expect(new Set(names).size).toBe(names.length);
  });

  it('was checked on or before its updated date, within the stale window', () => {
    for (const e of catalog.cards) {
      expect(e.source.checkedOn <= catalog.updated, e.catalogId).toBe(true);
      expect(isStale(e, catalog.updated), e.catalogId).toBe(false);
    }
  });

  it('cites issuer pages over https', () => {
    for (const e of catalog.cards) expect(e.source.url, e.catalogId).toMatch(/^https:\/\/[a-z0-9.-]+\.(com|net)\//);
  });

  it('draws every card face with text readable on both ends of its gradient (WCAG 4.5:1)', () => {
    for (const e of catalog.cards) {
      for (const bg of [e.art.color, e.art.color2]) {
        expect(contrast(e.art.text, bg), `${e.catalogId} ${e.art.text} on ${bg}`).toBeGreaterThanOrEqual(4.5);
      }
    }
  });

  it('never pays less on a brand or child category than an undated, uncapped rule on its parent', () => {
    const problems: string[] = [];
    for (const e of catalog.cards) {
      for (const saved of choiceCombinations(e)) {
        const rules = instantiate(e, saved).rules;
        for (const r of rules) {
          for (const up of categoryChain(r.category).slice(1)) {
            for (const p of rules) {
              if (p.category !== up || p.from || p.until || p.capUsdPerYear !== undefined) continue;
              if (r.rate < p.rate) problems.push(`${e.catalogId} ${JSON.stringify(saved)}: ${r.category} ${r.rate} < ${up} ${p.rate}`);
            }
          }
        }
      }
    }
    expect(problems).toEqual([]);
  });

  it('has no rule at or below the base rate of its card, with any answers', () => {
    const problems: string[] = [];
    for (const e of catalog.cards) {
      for (const saved of choiceCombinations(e)) {
        const card = instantiate(e, saved);
        for (const r of card.rules) if (r.rate <= card.baseRate) problems.push(`${e.catalogId} ${r.category} ${r.rate} <= base ${card.baseRate}`);
      }
    }
    expect(problems).toEqual([]);
  });

  it('uses every currency it lists, and every issuer alias names a real issuer', () => {
    const used = new Set(catalog.cards.flatMap((e) => [e.card.currency, ...(e.options ?? []).flatMap((o) => o.choices.map((c) => c.set?.currency).filter(Boolean))]));
    expect(Object.keys(catalog.currencies).filter((c) => !used.has(c))).toEqual([]);
    const issuers = new Set(catalog.cards.map((e) => e.issuer));
    expect(Object.keys(catalog.issuerAliases ?? {}).filter((i) => !issuers.has(i))).toEqual([]);
  });

  it('links all six cards of the bundled fixture silently: same earn fields with default answers', () => {
    const { linked } = linkCatalog(fixture as CardsFile, catalog);
    expect(linked.map((l) => l.cardId).sort()).toEqual(
      ['amex-blue-cash-everyday', 'amex-gold', 'chase-freedom-unlimited', 'chase-sapphire-preferred', 'citi-aa-platinum', 'united-explorer'],
    );
    expect(linked.filter((l) => l.differs)).toEqual([]);
  });

  it('finds Aviator Red under the Citi card it converted to', () => {
    expect(searchCatalog(catalog, 'aviator red').map((e) => e.catalogId)).toEqual(['citi-aa-platinum']);
  });

  it('ships IHG Premier without the travel bonus that ends 2026-12-31', () => {
    const ihg = catalog.cards.find((e) => e.catalogId === 'ihg-premier');
    expect(ihg).toBeDefined();
    expect(ihg!.card.rules.filter((r) => r.until !== undefined && r.until <= '2026-12-31')).toEqual([]);
  });

  it('expresses the AAdvantage Platinum Select change of 2027-01-24 as dated rules and a fee change', () => {
    const aa = catalog.cards.find((e) => e.catalogId === 'citi-aa-platinum')!;
    expect(aa.feeChange).toEqual({ from: '2027-01-24', annualFeeUsd: 150 });
    const dated = aa.card.rules.filter((r) => r.from === '2027-01-24').map((r) => r.category).sort();
    expect(dated).toEqual(['aa_hotels_cars', 'ev_charging', 'rideshare_transit', 'streaming']);
  });
});

interface HandCheckedCase {
  id: string;
  catalogId: string;
  choices?: Record<string, string[]>;
  input: PurchaseContext;
  capReached?: string[];
  rate: number;
  basis?: Basis;
  why: string;
}

describe('hand-checked rates (data/catalog_tests.json)', () => {
  const cases = handChecked.cases as HandCheckedCase[];

  it('covers every catalog card', () => {
    expect(new Set(cases.map((c) => c.catalogId))).toEqual(new Set(catalog.cards.map((e) => e.catalogId)));
  });

  it.each(cases.map((c) => [c.id, c] as const))('%s', (_, c) => {
    const entry = catalog.cards.find((e) => e.catalogId === c.catalogId)!;
    const empty: CardsFile = { version: 1, updated: catalog.updated, pointValuesCents: {}, cards: [] };
    const { file, card } = addFromCatalog(empty, catalog, entry, c.choices);
    const capState: CapState = c.capReached ? { [card.id]: Object.fromEntries(c.capReached.map((k) => [k, { reached: true }])) } : {};
    const r = recommend(file, null, c.input, { capState });
    expect(r.cardId, c.why).toBe(card.id);
    expect(r.rate, c.why).toBe(c.rate);
    if (c.basis) expect(r.basis, c.why).toBe(c.basis);
  });
});
