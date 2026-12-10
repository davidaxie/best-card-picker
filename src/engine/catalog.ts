// The card catalog (data/catalog.json): validation, turning a catalog entry into a
// card, adding it to a cards file, update and review, search, and the text the
// preview shows. The Swift port is BestCardEngine/Catalog.swift; both are checked
// against each other by ios/scripts/parity/catalog.test.ts. Scoring never reads the
// catalog: a card added from it is an ordinary cards.json card.
import { CATEGORY_INFO, categoryLabel, isCashCurrency, isUmbrella, isValidDate, recommend, round4, ruleActive } from './recommend';
import type { Card, CardsFile, Category, EngineOptions, Network, PerkPreference, Rule } from './types';
import { CATEGORIES, NETWORKS } from './types';
import {
  allowedKeys,
  checkCapGroups,
  checkOptional,
  checkRule,
  finish,
  ID_RE,
  isNum,
  isObj,
  KEY_RE,
  privacyScan,
  validateCardsFile,
  type Obj,
  type ValidationResult,
} from './validate';

// ---------- Types ----------

export interface CatalogTier {
  label: string;
  cents: number;
}

export interface CatalogCurrency {
  label: string;
  /** Default point value in cents. Never overwrites a value the user already has. */
  defaultCents: number;
  note?: string;
  /** No issuer cash value: the default is a placeholder and the app asks. */
  estimate?: boolean;
  /**
   * Point values that depend on a bank relationship tier (BofA Rewards). The
   * new-currency prompt offers these; the first is the default.
   */
  tiers?: CatalogTier[];
}

export type CatalogStatus = 'open' | 'closed_to_new' | 'discontinued';
export type CatalogKind = 'cash' | 'travel' | 'airline' | 'hotel';
export const CATALOG_KINDS: readonly CatalogKind[] = ['cash', 'travel', 'airline', 'hotel'];
const STATUSES: readonly CatalogStatus[] = ['open', 'closed_to_new', 'discontinued'];

/** The card fields a catalog entry and its options may set. */
export type CatalogCard = Omit<Card, 'id' | 'enabled' | 'last4' | 'verify' | 'catalogId' | 'catalogRevision' | 'catalogEdited' | 'catalogChoices'>;

export interface CatalogChoice {
  id: string;
  label: string;
  addRules?: Rule[];
  set?: { network?: Network; baseRate?: number; currency?: string };
  addPreferredFor?: PerkPreference[];
  /** A bonus this choice gives that the app can't score ("3% on home improvement"). */
  unscored?: string;
}

export interface CatalogOption {
  id: string;
  question: string;
  /** How many choices to pick. */
  pick: number;
  /** The preselected choice ids; exactly `pick` of them. */
  default: string[];
  choices: CatalogChoice[];
}

/** A published rotating-bonus quarter. Activating it adds its rules, dated from..until. */
export interface CatalogQuarter {
  id: string;
  label: string;
  from: string;
  until: string;
  /** "Grocery stores (not Walmart or Target) and dining" */
  text: string;
  rules: Rule[];
  /** Activation deadline, if the issuer publishes one. */
  activateBy?: string;
}

export interface CatalogUnscored {
  text: string;
  from?: string;
  until?: string;
}

export interface CatalogEntry {
  catalogId: string;
  revision: number;
  status: CatalogStatus;
  issuer: string;
  kind: CatalogKind;
  aliases?: string[];
  annualFeeUsd: number;
  /** An announced fee change: "$99 -> $150 from Jan 24, 2027". */
  feeChange?: { from: string; annualFeeUsd: number };
  perks?: string[];
  unscored?: CatalogUnscored[];
  source: { url: string; checkedOn: string; kind: 'issuer' | 'mixed' | 'secondary' };
  art: { color: string; color2: string; text: string };
  card: CatalogCard;
  options?: CatalogOption[];
  quarters?: CatalogQuarter[];
  /** Card fields not confirmed on an issuer source; copied into the card's verify list. */
  verify?: string[];
  /** Discontinued: the catalog id it became. */
  replacedBy?: string;
  /** The date it became replacedBy. */
  replacedOn?: string;
  /** Older catalog or card ids that link to this entry. */
  replaces?: string[];
}

export interface CatalogFile {
  version: 1;
  updated: string;
  currencies: Record<string, CatalogCurrency>;
  /** Extra search words per issuer: "American Express" -> ["Amex"]. */
  issuerAliases?: Record<string, string[]>;
  cards: CatalogEntry[];
}

/** catalogChoices key for activated rotating quarters. Option ids may not use it. */
export const QUARTERS_KEY = 'quarters';

// ---------- Validation ----------

const ENTRY_KEYS = [
  'catalogId', 'revision', 'status', 'issuer', 'kind', 'aliases', 'annualFeeUsd', 'feeChange', 'perks', 'unscored', 'source',
  'art', 'card', 'options', 'quarters', 'verify', 'replacedBy', 'replacedOn', 'replaces',
];
const CATALOG_CARD_KEYS = ['name', 'shortCode', 'color', 'network', 'currency', 'foreignFeePct', 'baseRate', 'rules', 'preferredFor', 'note'];
const HEX_RE = /^#[0-9A-Fa-f]{6}$/;
const CURRENCY_RE = /^[a-z0-9_]+$/;
/** More combinations than this means an entry is too complicated to check, so it's refused. */
const MAX_COMBINATIONS = 1000;

const isStr = (v: unknown): v is string => typeof v === 'string' && v.trim() !== '';
const isStrList = (v: unknown): v is string[] => Array.isArray(v) && v.every(isStr);

function checkDate(v: unknown, path: string, errors: string[]): void {
  if (!isValidDate(v)) errors.push(`${path}: must be a real YYYY-MM-DD date`);
}

function checkPerkPreferences(v: unknown, path: string, errors: string[]): void {
  if (!Array.isArray(v)) return void errors.push(`${path}: must be a list`);
  v.forEach((x, j) => {
    const pp = `${path}[${j}]`;
    if (!isObj(x)) return void errors.push(`${pp}: must be an object`);
    allowedKeys(x, ['category', 'reason'], pp, errors);
    if (typeof x.category !== 'string' || !(CATEGORIES as readonly string[]).includes(x.category)) errors.push(`${pp}.category: unknown category`);
    if (!isStr(x.reason)) errors.push(`${pp}.reason: required text`);
  });
}

function checkRules(v: unknown, path: string, errors: string[], allowDates: boolean): void {
  if (!Array.isArray(v)) return void errors.push(`${path}: must be a list`);
  v.forEach((r, j) => {
    checkRule(r, `${path}[${j}]`, errors);
    if (!allowDates && isObj(r) && (r.from !== undefined || r.until !== undefined)) {
      errors.push(`${path}[${j}]: quarter rules take their dates from the quarter`);
    }
  });
}

function checkChoice(c: unknown, path: string, currencies: Obj, errors: string[]): void {
  if (!isObj(c)) return void errors.push(`${path}: must be an object`);
  allowedKeys(c, ['id', 'label', 'addRules', 'set', 'addPreferredFor', 'unscored'], path, errors);
  if (typeof c.id !== 'string' || !KEY_RE.test(c.id)) errors.push(`${path}.id: lowercase letters, digits, - and _`);
  if (!isStr(c.label)) errors.push(`${path}.label: required text`);
  if (c.addRules !== undefined) checkRules(c.addRules, `${path}.addRules`, errors, true);
  if (c.addPreferredFor !== undefined) checkPerkPreferences(c.addPreferredFor, `${path}.addPreferredFor`, errors);
  if (c.unscored !== undefined && !isStr(c.unscored)) errors.push(`${path}.unscored: text`);
  if (c.set !== undefined) {
    if (!isObj(c.set)) errors.push(`${path}.set: must be an object`);
    else {
      allowedKeys(c.set, ['network', 'baseRate', 'currency'], `${path}.set`, errors);
      if (c.set.network !== undefined && !(NETWORKS as readonly unknown[]).includes(c.set.network)) errors.push(`${path}.set.network: one of ${NETWORKS.join(', ')}`);
      if (c.set.baseRate !== undefined && (!isNum(c.set.baseRate) || c.set.baseRate < 0 || c.set.baseRate > 100)) errors.push(`${path}.set.baseRate: number from 0 to 100`);
      if (c.set.currency !== undefined && (typeof c.set.currency !== 'string' || !(c.set.currency in currencies))) errors.push(`${path}.set.currency: not in currencies`);
    }
  }
}

function checkOption(o: unknown, path: string, currencies: Obj, errors: string[]): void {
  if (!isObj(o)) return void errors.push(`${path}: must be an object`);
  allowedKeys(o, ['id', 'question', 'pick', 'default', 'choices'], path, errors);
  if (typeof o.id !== 'string' || !KEY_RE.test(o.id) || o.id === QUARTERS_KEY) errors.push(`${path}.id: lowercase letters, digits, - and _, not "${QUARTERS_KEY}"`);
  if (!isStr(o.question)) errors.push(`${path}.question: required text`);
  if (!Array.isArray(o.choices) || o.choices.length < 2) return void errors.push(`${path}.choices: at least two choices`);
  o.choices.forEach((c, k) => checkChoice(c, `${path}.choices[${k}]`, currencies, errors));
  const ids = o.choices.map((c) => (isObj(c) ? c.id : undefined));
  if (new Set(ids).size !== ids.length) errors.push(`${path}.choices: duplicate choice id`);
  if (!Number.isInteger(o.pick) || (o.pick as number) < 1 || (o.pick as number) >= o.choices.length) errors.push(`${path}.pick: whole number from 1 to one less than the number of choices`);
  if (!isStrList(o.default) || o.default.length !== o.pick || new Set(o.default).size !== o.default.length || !o.default.every((d) => ids.includes(d))) {
    errors.push(`${path}.default: ${String(o.pick)} different choice ids`);
  }
}

function checkQuarter(q: unknown, path: string, errors: string[]): void {
  if (!isObj(q)) return void errors.push(`${path}: must be an object`);
  allowedKeys(q, ['id', 'label', 'from', 'until', 'text', 'rules', 'activateBy'], path, errors);
  if (typeof q.id !== 'string' || !KEY_RE.test(q.id)) errors.push(`${path}.id: lowercase letters, digits, - and _`);
  if (!isStr(q.label)) errors.push(`${path}.label: required text`);
  if (!isStr(q.text)) errors.push(`${path}.text: required text`);
  checkDate(q.from, `${path}.from`, errors);
  checkDate(q.until, `${path}.until`, errors);
  if (isValidDate(q.from) && isValidDate(q.until) && q.until < q.from) errors.push(`${path}: until is before from`);
  if (q.activateBy !== undefined) checkDate(q.activateBy, `${path}.activateBy`, errors);
  checkRules(q.rules, `${path}.rules`, errors, false);
  if (Array.isArray(q.rules) && q.rules.length === 0) errors.push(`${path}.rules: at least one rule`);
}

function checkEntryShape(e: Obj, p: string, currencies: Obj, errors: string[]): void {
  allowedKeys(e, ENTRY_KEYS, p, errors);
  if (typeof e.catalogId !== 'string' || !ID_RE.test(e.catalogId)) errors.push(`${p}.catalogId: lowercase letters, digits and dashes, at most 41`);
  if (!Number.isInteger(e.revision) || (e.revision as number) < 1) errors.push(`${p}.revision: whole number from 1`);
  if (!(STATUSES as readonly unknown[]).includes(e.status)) errors.push(`${p}.status: one of ${STATUSES.join(', ')}`);
  if (!(CATALOG_KINDS as readonly unknown[]).includes(e.kind)) errors.push(`${p}.kind: one of ${CATALOG_KINDS.join(', ')}`);
  if (!isStr(e.issuer)) errors.push(`${p}.issuer: required text`);
  if (e.aliases !== undefined && !isStrList(e.aliases)) errors.push(`${p}.aliases: list of text`);
  if (!isNum(e.annualFeeUsd) || e.annualFeeUsd < 0) errors.push(`${p}.annualFeeUsd: number from 0`);
  if (e.feeChange !== undefined) {
    if (!isObj(e.feeChange)) errors.push(`${p}.feeChange: must be an object`);
    else {
      allowedKeys(e.feeChange, ['from', 'annualFeeUsd'], `${p}.feeChange`, errors);
      checkDate(e.feeChange.from, `${p}.feeChange.from`, errors);
      if (!isNum(e.feeChange.annualFeeUsd) || e.feeChange.annualFeeUsd < 0) errors.push(`${p}.feeChange.annualFeeUsd: number from 0`);
    }
  }
  if (e.perks !== undefined && !isStrList(e.perks)) errors.push(`${p}.perks: list of text`);
  if (e.unscored !== undefined) {
    if (!Array.isArray(e.unscored)) errors.push(`${p}.unscored: must be a list`);
    else
      e.unscored.forEach((u, k) => {
        const up = `${p}.unscored[${k}]`;
        if (!isObj(u)) return void errors.push(`${up}: must be an object`);
        allowedKeys(u, ['text', 'from', 'until'], up, errors);
        if (!isStr(u.text)) errors.push(`${up}.text: required text`);
        if (u.from !== undefined) checkDate(u.from, `${up}.from`, errors);
        if (u.until !== undefined) checkDate(u.until, `${up}.until`, errors);
        if (isValidDate(u.from) && isValidDate(u.until) && u.until < u.from) errors.push(`${up}: until is before from`);
      });
  }
  if (!isObj(e.source)) errors.push(`${p}.source: required`);
  else {
    allowedKeys(e.source, ['url', 'checkedOn', 'kind'], `${p}.source`, errors);
    if (typeof e.source.url !== 'string' || !/^https:\/\/[^\s/]+\.[^\s]+$/.test(e.source.url)) errors.push(`${p}.source.url: an https link`);
    checkDate(e.source.checkedOn, `${p}.source.checkedOn`, errors);
    if (!['issuer', 'mixed', 'secondary'].includes(e.source.kind as string)) errors.push(`${p}.source.kind: issuer, mixed or secondary`);
  }
  if (!isObj(e.art)) errors.push(`${p}.art: required`);
  else {
    allowedKeys(e.art, ['color', 'color2', 'text'], `${p}.art`, errors);
    for (const k of ['color', 'color2', 'text'] as const) {
      if (typeof e.art[k] !== 'string' || !HEX_RE.test(e.art[k] as string)) errors.push(`${p}.art.${k}: must look like #1A4C8B`);
    }
  }
  if (!isObj(e.card)) errors.push(`${p}.card: required`);
  else {
    allowedKeys(e.card, CATALOG_CARD_KEYS, `${p}.card`, errors);
    if (typeof e.card.currency !== 'string' || !(e.card.currency in currencies)) errors.push(`${p}.card.currency: not in currencies`);
    if (Array.isArray(e.card.rules)) checkCapGroups(e.card.rules, `${p}.card.rules`, errors);
  }
  if (e.verify !== undefined && !isStrList(e.verify)) errors.push(`${p}.verify: list of field names`);
  if (e.replaces !== undefined && (!Array.isArray(e.replaces) || !e.replaces.every((r) => typeof r === 'string' && ID_RE.test(r)))) errors.push(`${p}.replaces: list of ids`);
  if (e.replacedOn !== undefined) checkDate(e.replacedOn, `${p}.replacedOn`, errors);
  if ((e.replacedBy !== undefined || e.replacedOn !== undefined) && e.status !== 'discontinued') errors.push(`${p}: only a discontinued card has replacedBy or replacedOn`);
  if (e.options !== undefined) {
    if (!Array.isArray(e.options)) errors.push(`${p}.options: must be a list`);
    else {
      e.options.forEach((o, k) => checkOption(o, `${p}.options[${k}]`, currencies, errors));
      const ids = e.options.map((o) => (isObj(o) ? o.id : undefined));
      if (new Set(ids).size !== ids.length) errors.push(`${p}.options: duplicate option id`);
    }
  }
  if (e.quarters !== undefined) {
    if (!Array.isArray(e.quarters)) errors.push(`${p}.quarters: must be a list`);
    else {
      e.quarters.forEach((q, k) => checkQuarter(q, `${p}.quarters[${k}]`, errors));
      const ids = e.quarters.map((q) => (isObj(q) ? q.id : undefined));
      if (new Set(ids).size !== ids.length) errors.push(`${p}.quarters: duplicate quarter id`);
    }
  }
}

/** Every card an entry can produce must pass the cards.json validator. */
function checkInstantiations(entry: CatalogEntry, catalog: CatalogFile, p: string, errors: string[]): void {
  const combos = choiceCombinations(entry);
  if (combos.length > MAX_COMBINATIONS) return void errors.push(`${p}: more than ${MAX_COMBINATIONS} option combinations`);
  const pointValuesCents = Object.fromEntries(Object.entries(catalog.currencies).map(([k, v]) => [k, v.defaultCents]));
  for (const choices of combos) {
    const card: Card = { id: entry.catalogId, ...instantiate(entry, choices) };
    const result = validateCardsFile({ version: 1, updated: isValidDate(catalog.updated) ? catalog.updated : '2000-01-01', pointValuesCents, cards: [card] });
    for (const err of result.errors) errors.push(`${p} with ${JSON.stringify(choices)}: ${err.replace(/^cards\[0\]\.?/, '')}`);
    if (!result.ok) return; // one failing combination is enough to report
  }
}

function checkTiers(tiers: unknown, defaultCents: unknown, cp: string, errors: string[]): void {
  if (!Array.isArray(tiers) || tiers.length < 2) {
    errors.push(`${cp}.tiers: a list of at least two tiers`);
    return;
  }
  tiers.forEach((t, k) => {
    if (!isObj(t)) {
      errors.push(`${cp}.tiers[${k}]: must be an object`);
      return;
    }
    allowedKeys(t, ['label', 'cents'], `${cp}.tiers[${k}]`, errors);
    if (!isStr(t.label)) errors.push(`${cp}.tiers[${k}].label: required text`);
    if (!isNum(t.cents) || t.cents < 0 || t.cents > 100) errors.push(`${cp}.tiers[${k}].cents: number from 0 to 100`);
  });
  const first = tiers[0];
  if (isObj(first) && first.cents !== defaultCents) errors.push(`${cp}.tiers: the first tier must equal defaultCents`);
}

export function validateCatalogFile(input: unknown): ValidationResult<CatalogFile> {
  const errors: string[] = [];
  if (!isObj(input)) return { ok: false, errors: ['catalog.json must be a JSON object'] };
  allowedKeys(input, ['version', 'updated', 'currencies', 'issuerAliases', 'cards'], 'catalog.json', errors);
  if (input.version !== 1) errors.push('version: must be 1');
  checkDate(input.updated, 'updated', errors);

  const currencies = isObj(input.currencies) ? input.currencies : {};
  if (!isObj(input.currencies) || Object.keys(input.currencies).length === 0) errors.push('currencies: must be an object with at least one currency');
  for (const [k, v] of Object.entries(currencies)) {
    const cp = `currencies.${k}`;
    if (!CURRENCY_RE.test(k)) errors.push(`${cp}: currency names use a-z, 0-9 and _`);
    if (!isObj(v)) {
      errors.push(`${cp}: must be an object`);
      continue;
    }
    allowedKeys(v, ['label', 'defaultCents', 'note', 'estimate', 'tiers'], cp, errors);
    if (!isStr(v.label)) errors.push(`${cp}.label: required text`);
    if (!isNum(v.defaultCents) || v.defaultCents < 0 || v.defaultCents > 100) errors.push(`${cp}.defaultCents: number from 0 to 100`);
    checkOptional(v, 'note', 'string', cp, errors);
    checkOptional(v, 'estimate', 'boolean', cp, errors);
    if (v.tiers !== undefined) checkTiers(v.tiers, v.defaultCents, cp, errors);
  }
  if (input.issuerAliases !== undefined) {
    if (!isObj(input.issuerAliases) || !Object.values(input.issuerAliases).every(isStrList)) errors.push('issuerAliases: issuer name -> list of words');
  }

  if (!Array.isArray(input.cards) || input.cards.length === 0) errors.push('cards: must be a non-empty list');
  else {
    const ids = new Set<string>();
    const linkIds = new Map<string, string>();
    input.cards.forEach((e, i) => {
      const p = `cards[${i}]`;
      if (!isObj(e)) return void errors.push(`${p}: must be an object`);
      const before = errors.length;
      checkEntryShape(e, p, currencies, errors);
      const id = typeof e.catalogId === 'string' ? e.catalogId : `#${i}`;
      if (ids.has(id)) errors.push(`${p}.catalogId: duplicate "${id}"`);
      ids.add(id);
      for (const link of [id, ...(Array.isArray(e.replaces) ? (e.replaces as string[]) : [])]) {
        const owner = linkIds.get(link);
        if (owner !== undefined && owner !== id) errors.push(`${p}: id "${link}" also links to ${owner}`);
        linkIds.set(link, id);
      }
      // Instantiate only an entry whose shape is right; otherwise the errors would repeat.
      if (errors.length === before) checkInstantiations(e as unknown as CatalogEntry, input as unknown as CatalogFile, p, errors);
    });
    input.cards.forEach((e, i) => {
      if (isObj(e) && typeof e.replacedBy === 'string' && !ids.has(e.replacedBy)) errors.push(`cards[${i}].replacedBy: no catalog entry "${e.replacedBy}"`);
    });
  }

  privacyScan(input, 'catalog.json', errors);
  return finish<CatalogFile>(errors, input);
}

// ---------- Instantiation ----------

function clone<T>(x: T): T {
  return JSON.parse(JSON.stringify(x)) as T;
}

/**
 * The choices an entry will use: each saved answer that still fits its option
 * (right count, known ids), else the option's default. Choice ids come back in
 * the option's order. `invalid` lists options whose saved answer didn't fit,
 * so Update can ask them again. Activated quarters keep only known quarter ids.
 */
export function resolveChoices(entry: CatalogEntry, saved: Record<string, string[]> | undefined): { choices: Record<string, string[]>; invalid: string[] } {
  const choices: Record<string, string[]> = {};
  const invalid: string[] = [];
  for (const opt of entry.options ?? []) {
    const ids = opt.choices.map((c) => c.id);
    const want = saved?.[opt.id];
    const fits = want !== undefined && want.length === opt.pick && new Set(want).size === want.length && want.every((w) => ids.includes(w));
    if (want !== undefined && !fits) invalid.push(opt.id);
    const picked = fits ? want : opt.default;
    choices[opt.id] = ids.filter((id) => picked.includes(id));
  }
  const quarters = (entry.quarters ?? []).map((q) => q.id).filter((id) => saved?.[QUARTERS_KEY]?.includes(id));
  if (quarters.length) choices[QUARTERS_KEY] = quarters;
  return { choices, invalid };
}

/**
 * A catalog entry plus answers -> a card without its id. Order is fixed: the
 * entry's rules, then each option's choices in catalog order, then activated
 * quarters in catalog order (their rules dated from..until).
 */
export function instantiate(entry: CatalogEntry, saved?: Record<string, string[]>): Omit<Card, 'id'> {
  const { choices } = resolveChoices(entry, saved);
  const card = clone(entry.card) as Omit<Card, 'id'>;
  for (const opt of entry.options ?? []) {
    for (const choice of opt.choices) {
      if (!choices[opt.id]!.includes(choice.id)) continue;
      if (choice.set?.network !== undefined) card.network = choice.set.network;
      if (choice.set?.baseRate !== undefined) card.baseRate = choice.set.baseRate;
      if (choice.set?.currency !== undefined) card.currency = choice.set.currency;
      if (choice.addRules) card.rules.push(...clone(choice.addRules));
      if (choice.addPreferredFor) card.preferredFor = [...(card.preferredFor ?? []), ...clone(choice.addPreferredFor)];
    }
  }
  for (const q of entry.quarters ?? []) {
    if (!choices[QUARTERS_KEY]?.includes(q.id)) continue;
    for (const r of q.rules) card.rules.push({ ...clone(r), from: q.from, until: q.until });
  }
  if (entry.verify?.length) card.verify = [...entry.verify];
  card.catalogId = entry.catalogId;
  card.catalogRevision = entry.revision;
  if (Object.keys(choices).length) card.catalogChoices = choices;
  return card;
}

function subsets<T>(xs: T[], k: number): T[][] {
  if (k === 0) return [[]];
  if (xs.length < k) return [];
  const [head, ...rest] = xs as [T, ...T[]];
  return [...subsets(rest, k - 1).map((s) => [head, ...s]), ...subsets(rest, k)];
}

/**
 * Every answer set an entry can take: all picks of every option, times no
 * quarters, each quarter alone and (with two or more) all quarters.
 */
export function choiceCombinations(entry: CatalogEntry): Record<string, string[]>[] {
  let combos: Record<string, string[]>[] = [{}];
  for (const opt of entry.options ?? []) {
    const picks = subsets(opt.choices.map((c) => c.id), opt.pick);
    combos = combos.flatMap((c) => picks.map((pick) => ({ ...c, [opt.id]: pick })));
  }
  const q = (entry.quarters ?? []).map((x) => x.id);
  const quarterSets: string[][] = [[], ...q.map((id) => [id]), ...(q.length > 1 ? [q] : [])];
  return combos.flatMap((c) => quarterSets.map((qs) => (qs.length ? { ...c, [QUARTERS_KEY]: qs } : { ...c })));
}

// ---------- Adding, editing, updating ----------

export function findEntry(catalog: CatalogFile, catalogId: string | undefined): CatalogEntry | undefined {
  return catalogId === undefined ? undefined : catalog.cards.find((e) => e.catalogId === catalogId);
}

/** The entry a stored card id links to: its own id or one listed in `replaces`. */
export function entryForCardId(catalog: CatalogFile, id: string): CatalogEntry | undefined {
  return catalog.cards.find((e) => e.catalogId === id || e.replaces?.includes(id));
}

/** catalogId, then catalogId-2, -3, ... trimmed so the id stays within 41 characters. */
export function uniqueCardId(base: string, taken: Iterable<string>): string {
  const used = new Set(taken);
  if (!used.has(base)) return base;
  for (let n = 2; ; n++) {
    const suffix = `-${n}`;
    const id = `${base.slice(0, 41 - suffix.length).replace(/-+$/, '')}${suffix}`;
    if (!used.has(id)) return id;
  }
}

export interface AddResult {
  file: CardsFile;
  card: Card;
  /** Currencies that were missing and now use the catalog default (ask the user once). */
  addedCurrencies: string[];
}

/**
 * Add a catalog card at the end of the list. Missing point values come from the
 * catalog default; a value the user already has is never overwritten.
 */
export function addFromCatalog(file: CardsFile, catalog: CatalogFile, entry: CatalogEntry, saved?: Record<string, string[]>, today?: string): AddResult {
  const id = uniqueCardId(entry.catalogId, file.cards.map((c) => c.id));
  const card: Card = { id, ...instantiate(entry, saved) };
  const pointValuesCents = { ...file.pointValuesCents };
  const addedCurrencies: string[] = [];
  if (!(card.currency in pointValuesCents)) {
    pointValuesCents[card.currency] = catalog.currencies[card.currency]?.defaultCents ?? 1;
    addedCurrencies.push(card.currency);
  }
  const next: CardsFile = { ...clone(file), pointValuesCents, cards: [...clone(file.cards), card] };
  if (today !== undefined) next.updated = today;
  return { file: next, card, addedCurrencies };
}

/** The fields that change a pick: compared to tell an edited card from a catalog one. */
function ruleKey(r: Rule): string {
  return JSON.stringify([r.category, r.rate, r.capUsdPerYear ?? null, r.capPeriod ?? 'year', r.capGroup ?? null, r.usOnly === true, r.from ?? null, r.until ?? null]);
}

export function earnKey(card: Pick<Card, 'network' | 'currency' | 'foreignFeePct' | 'baseRate' | 'rules' | 'preferredFor'>): string {
  return JSON.stringify([
    card.network,
    card.currency,
    card.foreignFeePct,
    card.baseRate,
    card.rules.map(ruleKey).sort(),
    (card.preferredFor ?? []).map((p) => p.category).sort(),
  ]);
}

/** True when two cards earn the same everywhere. Notes, verify flags and perk reasons don't count. */
export function earnFieldsEqual(a: Parameters<typeof earnKey>[0], b: Parameters<typeof earnKey>[0]): boolean {
  return earnKey(a) === earnKey(b);
}

/** After an editor save: a catalog card whose earn fields changed is marked edited. */
export function markEdited(before: Card, after: Card): Card {
  if (after.catalogId === undefined || after.catalogEdited || earnFieldsEqual(before, after)) return after;
  return { ...after, catalogEdited: true };
}

/** A newer catalog revision exists for this card. */
export function hasUpdate(card: Card, catalog: CatalogFile): boolean {
  const entry = findEntry(catalog, card.catalogId);
  return entry !== undefined && (card.catalogRevision ?? 0) < entry.revision;
}

/**
 * Update card / Reset to catalog rules: earn fields, note and verify list from the
 * entry's current revision with the card's saved answers. The id, nickname, badge,
 * colour, last digits and on/off switch stay as they are.
 */
export function applyCatalog(card: Card, entry: CatalogEntry, saved: Record<string, string[]> | undefined = card.catalogChoices): Card {
  const fresh = instantiate(entry, saved);
  const out: Card = { ...fresh, id: card.id, name: card.name };
  for (const key of ['shortCode', 'color', 'enabled', 'last4'] as const) {
    if (card[key] === undefined) delete out[key];
    else (out as unknown as Record<string, unknown>)[key] = card[key];
  }
  return out;
}

/** Keep mine: stop asking until the next revision. */
export function keepMine(card: Card, entry: CatalogEntry): Card {
  return { ...card, catalogRevision: entry.revision, catalogEdited: true };
}

export interface LinkResult {
  file: CardsFile;
  /** Cards linked now. `differs`: their rules don't match the catalog, so show Review. */
  linked: { cardId: string; catalogId: string; differs: boolean }[];
}

/**
 * Migration (first launch with the catalog): link cards without a catalogId whose
 * id is a catalog id or listed in an entry's `replaces`. A card whose earn fields
 * match the entry (default answers) links silently; otherwise it is marked
 * edited, and the caller shows "Your rules differ from the catalog. [Review]".
 */
export function linkCatalog(file: CardsFile, catalog: CatalogFile): LinkResult {
  const linked: LinkResult['linked'] = [];
  const cards = file.cards.map((card) => {
    if (card.catalogId !== undefined) return card;
    const entry = entryForCardId(catalog, card.id);
    if (!entry) return card;
    const fresh = instantiate(entry);
    const differs = !earnFieldsEqual(card, fresh);
    const out: Card = { ...card, catalogId: entry.catalogId, catalogRevision: entry.revision };
    if (fresh.catalogChoices) out.catalogChoices = fresh.catalogChoices;
    if (differs) out.catalogEdited = true;
    linked.push({ cardId: card.id, catalogId: entry.catalogId, differs });
    return out;
  });
  return { file: { ...file, cards }, linked };
}

/**
 * Activate or clear a rotating quarter on a card: its dated rules are added or
 * taken off. Clearing takes off every rule dated exactly to the quarter, so a
 * rule from an older revision or one the user edited goes too.
 */
export function setQuarterActive(card: Card, entry: CatalogEntry, quarterId: string, on: boolean): Card {
  const quarter = entry.quarters?.find((q) => q.id === quarterId);
  if (!quarter) return card;
  const active = new Set(card.catalogChoices?.[QUARTERS_KEY] ?? []);
  if (active.has(quarterId) === on) return card;
  const dated = quarter.rules.map((r) => ({ ...clone(r), from: quarter.from, until: quarter.until }));
  const inQuarter = (r: Rule) => r.from === quarter.from && r.until === quarter.until;
  const rules = on ? [...clone(card.rules), ...dated] : card.rules.filter((r) => !inQuarter(r));
  if (on) active.add(quarterId);
  else active.delete(quarterId);
  const order = (entry.quarters ?? []).map((q) => q.id).filter((id) => active.has(id));
  const catalogChoices = { ...(card.catalogChoices ?? {}) };
  if (order.length) catalogChoices[QUARTERS_KEY] = order;
  else delete catalogChoices[QUARTERS_KEY];
  const out: Card = { ...card, rules };
  if (Object.keys(catalogChoices).length) out.catalogChoices = catalogChoices;
  else delete out.catalogChoices;
  return out;
}

/** Quarters worth showing on this date: current and upcoming ones, oldest first. */
export function currentQuarters(entry: CatalogEntry, date: string): CatalogQuarter[] {
  return (entry.quarters ?? []).filter((q) => q.until >= date);
}

// ---------- Text the preview, detail and update screens show ----------

const MONTHS = ['Jan', 'Feb', 'Mar', 'Apr', 'May', 'Jun', 'Jul', 'Aug', 'Sep', 'Oct', 'Nov', 'Dec'];

/** "2027-01-24" -> "Jan 24, 2027". */
export function dateText(date: string): string {
  const [y, m, d] = date.split('-');
  return `${MONTHS[Number(m) - 1]} ${Number(d)}, ${y}`;
}

/** 50000 -> "$50,000"; 1500.5 -> "$1,500.50". */
export function usdText(amount: number): string {
  const cents = Math.round(amount * 100);
  const whole = Math.floor(cents / 100);
  const grouped = String(whole).replace(/\B(?=(\d{3})+(?!\d))/g, ',');
  return cents % 100 === 0 ? `$${grouped}` : `$${grouped}.${String(cents % 100).padStart(2, '0')}`;
}

function numText(x: number): string {
  return String(round4(x));
}

/** "4x" for points cards, "3%" for cash back. */
export function rateText(rate: number, currency: string): string {
  return isCashCurrency(currency) ? `${numText(rate)}%` : `${numText(rate)}x`;
}

const NETWORK_NAMES: Record<Network, string> = { visa: 'Visa', mastercard: 'Mastercard', amex: 'American Express', discover: 'Discover' };
export function networkName(n: Network): string {
  return NETWORK_NAMES[n];
}

function phrase(c: Category): string {
  return CATEGORY_INFO.find((x) => x.id === c)?.phrase ?? `on ${c}`;
}

/** "first $1,500 each quarter, shared"; null without a cap. */
export function capText(rule: Rule, card: Pick<Card, 'rules'>): string | null {
  if (rule.capUsdPerYear === undefined) return null;
  const amount = usdText(rule.capUsdPerYear);
  const period = rule.capPeriod ?? 'year';
  const text = period === 'year' ? `up to ${amount} a year` : `first ${amount} each ${period}`;
  const shared = rule.capGroup !== undefined && card.rules.filter((r) => r.capGroup === rule.capGroup).length > 1;
  return shared ? `${text}, shared` : text;
}

/** "from Jan 24, 2027", "until Dec 31, 2026", "Jan 1, 2027 to Mar 31, 2027"; null when undated. */
export function datesText(x: { from?: string; until?: string }): string | null {
  if (x.from !== undefined && x.until !== undefined) return `${dateText(x.from)} to ${dateText(x.until)}`;
  if (x.from !== undefined) return `from ${dateText(x.from)}`;
  if (x.until !== undefined) return `until ${dateText(x.until)}`;
  return null;
}

export interface EarnLine {
  /** null for the base rate ("Everything else"). */
  category: Category | null;
  rate: number;
  /** "8x", "5%". */
  rateText: string;
  label: string;
  /** Rate times point value, before any foreign fee. */
  centsPerDollar: number;
  /** Cap and dates: "first $1,500 each quarter, shared · from Jan 1, 2027". */
  detail: string | null;
  note: string | null;
  verify: boolean;
}

/**
 * The card's earn lines, highest value first, ending with "Everything else".
 * Rules that ended before `date` are left out; upcoming ones show their date.
 */
export function earnLines(card: Omit<Card, 'id'>, pointValueCents: number, date: string): EarnLine[] {
  const lines: EarnLine[] = card.rules
    .filter((r) => r.until === undefined || r.until >= date)
    .map((r) => {
      const detail = [capText(r, card), datesText(r), r.usOnly ? 'US purchases only' : null].filter((x): x is string => x !== null);
      return {
        category: r.category,
        rate: r.rate,
        rateText: rateText(r.rate, card.currency),
        label: categoryLabel(r.category),
        centsPerDollar: round4(r.rate * pointValueCents),
        detail: detail.length ? detail.join(' · ') : null,
        note: r.note ?? null,
        verify: r.verify === true,
      };
    });
  lines.sort((a, b) => b.rate - a.rate);
  lines.push({
    category: null,
    rate: card.baseRate,
    rateText: rateText(card.baseRate, card.currency),
    label: 'Everything else',
    centsPerDollar: round4(card.baseRate * pointValueCents),
    detail: null,
    note: null,
    verify: false,
  });
  return lines;
}

/**
 * The catalog list's one-line summary: the two strongest rules that apply on
 * `date`, "4x at restaurants · 4x at US supermarkets", or the base rate alone.
 */
export function earnSummary(card: Omit<Card, 'id'>, date: string): string {
  const best = new Map<Category, number>();
  for (const r of card.rules) {
    if (!ruleActive(r, date) || r.rate <= card.baseRate) continue;
    best.set(r.category, Math.max(best.get(r.category) ?? 0, r.rate));
  }
  const top = [...best.entries()].sort((a, b) => b[1] - a[1]).slice(0, 2);
  if (!top.length) return `${rateText(card.baseRate, card.currency)} on everything`;
  return top.map(([c, rate]) => `${rateText(rate, card.currency)} ${phrase(c)}`).join(' · ');
}

function ruleSummary(r: Rule, card: Pick<Card, 'rules' | 'currency'>): string {
  const parts = [`${rateText(r.rate, card.currency)} ${phrase(r.category)}`, capText(r, card), datesText(r), r.usOnly ? 'US purchases only' : null];
  return parts.filter((x): x is string => x !== null).join(', ');
}

/** Each rule with its slot (category and dates) and its position among rules in that slot. */
function slotted(rules: Rule[]): { order: [Rule, string, number][]; bySlot: Map<string, Rule[]> } {
  const bySlot = new Map<string, Rule[]>();
  const order: [Rule, string, number][] = [];
  for (const r of rules) {
    const key = JSON.stringify([r.category, r.from ?? null, r.until ?? null]);
    const list = bySlot.get(key) ?? [];
    order.push([r, key, list.length]);
    list.push(r);
    bySlot.set(key, list);
  }
  return { order, bySlot };
}

/**
 * What Update (or Review) would change, in words, from the user's card to the
 * catalog's. Empty when they earn the same.
 */
export function changeLines(mine: Omit<Card, 'id'>, theirs: Omit<Card, 'id'>, catalog: CatalogFile, entry?: CatalogEntry, date?: string): string[] {
  const out: string[] = [];
  const cur = (c: string) => catalog.currencies[c]?.label ?? c;
  if (entry?.feeChange && (date === undefined || entry.feeChange.from >= date)) {
    out.push(`Annual fee: ${usdText(entry.annualFeeUsd)} → ${usdText(entry.feeChange.annualFeeUsd)} from ${dateText(entry.feeChange.from)}`);
  }
  if (mine.network !== theirs.network) out.push(`Network: ${networkName(mine.network)} → ${networkName(theirs.network)}`);
  if (mine.currency !== theirs.currency) out.push(`Rewards: ${cur(mine.currency)} → ${cur(theirs.currency)}`);
  if (mine.foreignFeePct !== theirs.foreignFeePct) {
    const fee = (x: number) => (x === 0 ? 'none' : `${numText(x)}%`);
    out.push(`Foreign fee: ${fee(mine.foreignFeePct)} → ${fee(theirs.foreignFeePct)}`);
  }
  if (mine.baseRate !== theirs.baseRate) out.push(`Everything else: ${rateText(mine.baseRate, mine.currency)} → ${rateText(theirs.baseRate, theirs.currency)}`);

  // Rules pair up by category and dates; two rules in the same slot pair in order.
  const mineSlots = slotted(mine.rules);
  const theirsSlots = slotted(theirs.rules);
  for (const [r, key, i] of mineSlots.order) {
    const t = theirsSlots.bySlot.get(key)?.[i];
    if (!t) out.push(`Drops ${ruleSummary(r, mine)}`);
    else if (ruleKey(r) !== ruleKey(t)) out.push(`${categoryLabel(r.category)}: ${ruleSummary(r, mine)} → ${ruleSummary(t, theirs)}`);
  }
  for (const [t, key, i] of theirsSlots.order) if (!mineSlots.bySlot.get(key)?.[i]) out.push(`Adds ${ruleSummary(t, theirs)}`);

  const mineFirst = new Set((mine.preferredFor ?? []).map((p) => p.category));
  const theirsFirst = new Set((theirs.preferredFor ?? []).map((p) => p.category));
  for (const p of mine.preferredFor ?? []) if (!theirsFirst.has(p.category)) out.push(`No longer ranks first ${phrase(p.category)}`);
  for (const p of theirs.preferredFor ?? []) if (!mineFirst.has(p.category)) out.push(`Ranks first ${phrase(p.category)}: ${p.reason}`);
  return out;
}

/** The catalog's not-counted items still worth showing on this date. */
export function unscoredLines(entry: CatalogEntry, choices: Record<string, string[]> | undefined, date: string): string[] {
  const out: string[] = [];
  for (const u of entry.unscored ?? []) {
    if (u.until !== undefined && u.until < date) continue;
    const when = datesText(u);
    out.push(when ? `${u.text}, ${when}` : u.text);
  }
  const { choices: resolved } = resolveChoices(entry, choices);
  for (const opt of entry.options ?? []) {
    for (const c of opt.choices) if (c.unscored && resolved[opt.id]!.includes(c.id)) out.push(c.unscored);
  }
  return out;
}

// ---------- Card facts ----------

/** "No annual fee" or "$95 a year". */
export function feeText(entry: CatalogEntry): string {
  return entry.annualFeeUsd === 0 ? 'No annual fee' : `${usdText(entry.annualFeeUsd)} a year`;
}

/** "No longer offered to new applicants", "Became <card> on <date>", or null for an open card. */
export function statusText(entry: CatalogEntry, catalog: CatalogFile): string | null {
  if (entry.status === 'open') return null;
  if (entry.status === 'closed_to_new') return 'No longer offered to new applicants';
  const next = findEntry(catalog, entry.replacedBy)?.card.name;
  const when = entry.replacedOn ? ` on ${dateText(entry.replacedOn)}` : '';
  return next ? `Became ${next}${when}` : `Discontinued${when}`;
}

/** "Chase · Visa · $795 a year · No foreign fee". An announced fee change still ahead is added in brackets. */
export function factsLine(card: Pick<Card, 'network' | 'foreignFeePct'>, entry: CatalogEntry | undefined, today: string): string {
  const issuer = entry?.issuer ?? 'Custom card';
  const network = networkName(card.network);
  const parts = network === issuer ? [issuer] : [issuer, network]; // not "American Express · American Express"
  if (entry) {
    let fee = feeText(entry);
    if (entry.feeChange && entry.feeChange.from > today) fee += ` (${usdText(entry.feeChange.annualFeeUsd)} from ${dateText(entry.feeChange.from)})`;
    parts.push(fee);
  }
  parts.push(card.foreignFeePct === 0 ? 'No foreign fee' : `${numText(card.foreignFeePct)}% foreign fee`);
  return parts.join(' · ');
}

const VERIFY_FIELD_NAMES: Record<string, string> = {
  foreignFeePct: 'foreign fee',
  network: 'network',
  annualFeeUsd: 'annual fee',
  baseRate: 'base rate',
  rules: 'bonus rates',
  currency: 'rewards currency',
};

/** "Not confirmed with the issuer: foreign fee, network." for an entry's verify list, or null. */
export function unconfirmedText(fields: readonly string[] | undefined): string | null {
  if (!fields?.length) return null;
  return `Not confirmed with the issuer: ${fields.map((f) => VERIFY_FIELD_NAMES[f] ?? f).join(', ')}.`;
}

/** "chase.com" from "https://creditcards.chase.com/...": the last two labels of the host. */
export function siteName(url: string): string {
  const host = /^[a-z][a-z0-9+.-]*:\/\/([^/?#:]+)/i.exec(url)?.[1];
  return host ? host.split('.').slice(-2).join('.') : url;
}

/**
 * The entry Add adds: a discontinued card's replacement when the catalog has
 * it (PRD 6.2: Aviator Red shows "Became ..." with that card's Add), else the entry itself.
 */
export function addTarget(entry: CatalogEntry, catalog: CatalogFile): CatalogEntry {
  return (entry.status === 'discontinued' && findEntry(catalog, entry.replacedBy)) || entry;
}

/** "Ranks first on United flights: free checked bag": a perk preference in words. */
export function perkText(perk: PerkPreference): string {
  return `Ranks first ${phrase(perk.category)}: ${perk.reason}`;
}

/**
 * The alias a search matched when the card's own name and issuer don't, so
 * "aviator" explains why Citi / AAdvantage Platinum Select is listed. Null otherwise.
 */
export function aliasMatch(entry: CatalogEntry, query: string): string | null {
  const q = searchWords(query);
  if (!q.length) return null;
  const matches = (text: string) => {
    const words = searchWords(text);
    return q.every((w) => words.some((x) => x.startsWith(w)));
  };
  if (matches(`${entry.card.name} ${entry.issuer}`)) return null;
  return entry.aliases?.find(matches) ?? null;
}

/** Where the rules came from and when they were checked (PRD 6.3). */
export function sourceText(entry: CatalogEntry): string {
  const others = entry.source.kind === 'issuer' ? '' : ' and other sources';
  return `Rules from ${siteName(entry.source.url)}${others}, checked ${dateText(entry.source.checkedOn)}. Card terms change; your card agreement wins.`;
}

/** Days from `from` to `to` (both YYYY-MM-DD). */
export function daysBetween(from: string, to: string): number {
  const ms = (d: string) => Date.UTC(Number(d.slice(0, 4)), Number(d.slice(5, 7)) - 1, Number(d.slice(8, 10)));
  return Math.round((ms(to) - ms(from)) / 86_400_000);
}

/** PRD 9.1: checked more than 120 days before today. */
export const STALE_AFTER_DAYS = 120;
export function isStale(entry: CatalogEntry, date: string): boolean {
  return daysBetween(entry.source.checkedOn, date) > STALE_AFTER_DAYS;
}

// ---------- Search ----------

/** Lowercase words without accents: "Café Rewards+" -> ["cafe", "rewards"]. */
export function searchWords(text: string): string[] {
  return text
    .normalize('NFD')
    .replace(/[̀-ͯ]/g, '')
    .toLowerCase()
    .split(/[^a-z0-9]+/)
    .filter(Boolean);
}

export type CatalogFilter = 'noAnnualFee' | 'noForeignFee' | CatalogKind;
export const CATALOG_FILTERS: readonly CatalogFilter[] = ['noAnnualFee', 'noForeignFee', 'cash', 'travel', 'airline', 'hotel'];

/**
 * Catalog search. Every query word must start some word of the card's name,
 * issuer, issuer aliases or card aliases ("res" finds Sapphire Reserve). With an
 * empty query, discontinued cards are left out (search still finds them).
 * Fee filters must all hold; kind filters (cash, travel, airline, hotel) match
 * any of those picked. Results keep catalog order.
 */
export function searchCatalog(catalog: CatalogFile, query: string, filters: readonly CatalogFilter[] = []): CatalogEntry[] {
  const q = searchWords(query);
  const kinds = filters.filter((f): f is CatalogKind => (CATALOG_KINDS as readonly string[]).includes(f));
  return catalog.cards.filter((e) => {
    if (!q.length && e.status === 'discontinued') return false;
    if (filters.includes('noAnnualFee') && e.annualFeeUsd !== 0) return false;
    if (filters.includes('noForeignFee') && e.card.foreignFeePct !== 0) return false;
    if (kinds.length && !kinds.includes(e.kind)) return false;
    if (!q.length) return true;
    const words = searchWords([e.card.name, e.issuer, ...(catalog.issuerAliases?.[e.issuer] ?? []), ...(e.aliases ?? [])].join(' '));
    return q.every((w) => words.some((x) => x.startsWith(w)));
  });
}

// ---------- "Would be your pick for" ----------

/**
 * Categories a purchase can be: every category except a hidden umbrella that
 * has children (gas_ev: a purchase is gas or EV charging, not both).
 */
export function purchaseCategories(): Category[] {
  return CATEGORY_INFO.filter((c) => !isUmbrella(c.id)).map((c) => c.id);
}

/** Categories where the preview assumes an online purchase. */
export const ONLINE_CATEGORIES: readonly Category[] = [
  'us_online_retail', 'amazon', 'online_grocery', 'streaming', 'chase_travel', 'amex_travel_prepaid_hotel', 'aa_hotels_cars', 'vacation_rental',
];

/**
 * Where this card would be the pick, comparing the wallet with and without it,
 * for US purchases on `date` (in store, or online for ONLINE_CATEGORIES). The
 * card counts as turned on. A card already in the file keeps its place.
 */
export function wouldBePickFor(file: CardsFile, card: Card, opts: EngineOptions, date: string): Category[] {
  const on: Card = { ...card };
  delete on.enabled;
  const at = file.cards.findIndex((c) => c.id === card.id);
  const cards = at >= 0 ? file.cards.map((c, i) => (i === at ? on : c)) : [...file.cards, on];
  const withCard: CardsFile = { ...file, cards };
  const options: EngineOptions = { ...opts, disabledCards: (opts.disabledCards ?? []).filter((id) => id !== card.id) };
  return purchaseCategories().filter((category) => {
    const channel = ONLINE_CATEGORIES.includes(category) ? 'online' : 'in_store';
    return recommend(withCard, null, { category, channel, date }, options).cardId === card.id;
  });
}
