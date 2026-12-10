// Runtime validator for cards.json and merchants.json. Mirrors data/cards.schema.json and adds
// cross-field checks the schema cannot express. No dependencies, so it ships in the extension.
import { isUmbrella, isValidDate } from './recommend';
import { CAP_PERIODS, CATEGORIES, NETWORKS } from './types';
import type { CardsFile, Category, MerchantsFile } from './types';

export interface ValidationResult<T> {
  ok: boolean;
  errors: string[];
  value?: T;
}

export type Obj = Record<string, unknown>;
export const isObj = (v: unknown): v is Obj => typeof v === 'object' && v !== null && !Array.isArray(v);
export const isNum = (v: unknown): v is number => typeof v === 'number' && Number.isFinite(v);
const CATS = new Set<string>(CATEGORIES);
const NETS = new Set<string>(NETWORKS);

/**
 * Twelve or more digits with only spaces and dashes between them, however
 * many: "1234  5678 -- 9012". A phone number has fewer digits.
 */
const CARD_NUMBER_ALL = /\d(?:[ -]*\d){11,}/g;
/**
 * A real YYYY-MM-DD date that touches no other digit. Dates are taken out
 * before the check, so "2026-10-01 - 2026-12-31" in a note is two dates, not
 * a card number. A 4-4-4-4 or 4-6-5 card number never holds one.
 */
const ISO_DATE_ALL = /(?<!\d)(?:19|20)\d{2}-(?:0[1-9]|1[0-2])-(?:0[1-9]|[12]\d|3[01])(?!\d)/g;

/** Card-number runs in `text`, dates left out. Indexes are into `text`. */
function cardNumberRuns(text: string): RegExpMatchArray[] {
  const masked = text.replace(ISO_DATE_ALL, (date) => '_'.repeat(date.length));
  return [...masked.matchAll(CARD_NUMBER_ALL)];
}

/** Same rule as CardsValidator.containsCardNumber in the Swift package. */
export function looksLikeCardNumber(text: string): boolean {
  return cardNumberRuns(text).length > 0;
}

const FORBIDDEN_KEYS = /^(number|cardnumber|card_number|pan|cvv|cvc|csc|cvv2|exp|expiry|expiration|expirationdate|billingaddress|billing_address|address|zip|postalcode)$/i;

/** Error text quotes the input, so mask anything card-shaped: a pasted number never reaches the screen or a log. */
export function redactCardNumbers(text: string): string {
  let out = '';
  let last = 0;
  for (const run of cardNumberRuns(text)) {
    out += `${text.slice(last, run.index)}[card number removed]`;
    last = run.index! + run[0].length;
  }
  return out + text.slice(last);
}

/** The validators' common ending: redacted errors, and the value only when there are none. */
export function finish<T>(errors: string[], value: unknown): ValidationResult<T> {
  const safe = errors.map(redactCardNumbers);
  return safe.length ? { ok: false, errors: safe } : { ok: true, errors: safe, value: value as T };
}

export function privacyScan(v: unknown, path: string, errors: string[]): void {
  if (typeof v === 'string') {
    if (looksLikeCardNumber(v)) errors.push(`${path}: looks like a card number; card numbers are never stored`);
  } else if (Array.isArray(v)) {
    v.forEach((x, i) => privacyScan(x, `${path}[${i}]`, errors));
  } else if (isObj(v)) {
    for (const [k, x] of Object.entries(v)) {
      // The name is left out of the message: it may be the number itself.
      if (looksLikeCardNumber(k)) {
        errors.push(`${path}: a field name looks like a card number; card numbers are never stored`);
        continue;
      }
      if (FORBIDDEN_KEYS.test(k)) errors.push(`${path}.${k}: field not allowed (no card numbers, CVV, expiry or address)`);
      privacyScan(x, `${path}.${k}`, errors);
    }
  }
}

export function allowedKeys(o: Obj, keys: string[], path: string, errors: string[]): void {
  for (const k of Object.keys(o)) if (!keys.includes(k)) errors.push(`${path}: unknown field "${k}"`);
}

function checkNetworks(v: unknown, path: string, errors: string[]): void {
  if (v === undefined) return;
  if (!Array.isArray(v) || !v.every((n) => typeof n === 'string' && NETS.has(n))) {
    errors.push(`${path}: must be a list of ${NETWORKS.join(', ')}`);
  }
}

export function checkOptional(o: Obj, key: string, type: 'boolean' | 'string', path: string, errors: string[]): void {
  if (o[key] !== undefined && typeof o[key] !== type) errors.push(`${path}.${key}: must be a ${type}`);
}

function checkMerchant(m: unknown, path: string, errors: string[]): void {
  if (!isObj(m)) return void errors.push(`${path}: must be an object`);
  allowedKeys(m, ['match', 'name', 'category', 'inStoreNetworks', 'onlineNetworks', 'mayNotTakeAmex', 'verify', 'note'], path, errors);
  if (typeof m.match !== 'string' || !m.match.trim()) errors.push(`${path}.match: required text`);
  if (typeof m.category !== 'string' || !CATS.has(m.category)) errors.push(`${path}.category: unknown category "${String(m.category)}"`);
  else if (isUmbrella(m.category as Category)) errors.push(`${path}.category: "${m.category}" groups other categories; use one of them`);
  checkNetworks(m.inStoreNetworks, `${path}.inStoreNetworks`, errors);
  checkNetworks(m.onlineNetworks, `${path}.onlineNetworks`, errors);
  checkOptional(m, 'name', 'string', path, errors);
  checkOptional(m, 'mayNotTakeAmex', 'boolean', path, errors);
  checkOptional(m, 'verify', 'boolean', path, errors);
  checkOptional(m, 'note', 'string', path, errors);
}

const DATE_RE = /^\d{4}-\d{2}-\d{2}$/;
/** Card ids, catalog ids. */
export const ID_RE = /^[a-z0-9][a-z0-9-]{0,40}$/;
/** Cap group names, catalog option and choice ids. */
export const KEY_RE = /^[a-z0-9][a-z0-9_-]{0,40}$/;

const CARD_KEYS = [
  'id', 'name', 'shortCode', 'color', 'network', 'currency', 'foreignFeePct', 'baseRate', 'rules', 'preferredFor',
  'enabled', 'last4', 'verify', 'note', 'catalogId', 'catalogRevision', 'catalogEdited', 'catalogChoices',
];
export const RULE_KEYS = ['category', 'rate', 'capUsdPerYear', 'capPeriod', 'capGroup', 'usOnly', 'from', 'until', 'verify', 'note'];
const PERIODS = new Set<string>(CAP_PERIODS);

/** One rule of a card (also used for the catalog's addRules and quarter rules). */
export function checkRule(r: unknown, rp: string, errors: string[]): void {
  if (!isObj(r)) return void errors.push(`${rp}: must be an object`);
  allowedKeys(r, RULE_KEYS, rp, errors);
  if (typeof r.category !== 'string' || !CATS.has(r.category)) errors.push(`${rp}.category: unknown category "${String(r.category)}"`);
  if (!isNum(r.rate) || r.rate < 0 || r.rate > 100) errors.push(`${rp}.rate: number from 0 to 100`);
  if (r.capUsdPerYear !== undefined && (!isNum(r.capUsdPerYear) || r.capUsdPerYear <= 0)) errors.push(`${rp}.capUsdPerYear: positive number`);
  if (r.capPeriod !== undefined && (typeof r.capPeriod !== 'string' || !PERIODS.has(r.capPeriod))) errors.push(`${rp}.capPeriod: one of ${CAP_PERIODS.join(', ')}`);
  if (r.capGroup !== undefined && (typeof r.capGroup !== 'string' || !KEY_RE.test(r.capGroup))) errors.push(`${rp}.capGroup: lowercase letters, digits, - and _`);
  if ((r.capPeriod !== undefined || r.capGroup !== undefined) && r.capUsdPerYear === undefined) errors.push(`${rp}: capPeriod and capGroup need capUsdPerYear`);
  for (const k of ['from', 'until'] as const) {
    if (r[k] !== undefined && !isValidDate(r[k])) errors.push(`${rp}.${k}: must be a real YYYY-MM-DD date`);
  }
  if (isValidDate(r.from) && isValidDate(r.until) && r.until < r.from) errors.push(`${rp}: until is before from`);
  checkOptional(r, 'usOnly', 'boolean', rp, errors);
  checkOptional(r, 'verify', 'boolean', rp, errors);
  checkOptional(r, 'note', 'string', rp, errors);
}

/** Rules in one cap group share one cap, so they must agree on its amount and period. */
export function checkCapGroups(rules: unknown[], path: string, errors: string[]): void {
  const seen = new Map<string, string>();
  for (const r of rules) {
    if (!isObj(r) || typeof r.capGroup !== 'string') continue;
    const cap = `${String(r.capUsdPerYear)} per ${String(r.capPeriod ?? 'year')}`;
    const first = seen.get(r.capGroup);
    if (first === undefined) seen.set(r.capGroup, cap);
    else if (first !== cap) errors.push(`${path}: cap group "${r.capGroup}" has different caps (${first}, ${cap})`);
  }
}

function checkCatalogFields(c: Obj, p: string, errors: string[]): void {
  if (c.catalogId !== undefined && (typeof c.catalogId !== 'string' || !ID_RE.test(c.catalogId))) errors.push(`${p}.catalogId: lowercase letters, digits and dashes`);
  if (c.catalogRevision !== undefined && (!Number.isInteger(c.catalogRevision) || (c.catalogRevision as number) < 1)) errors.push(`${p}.catalogRevision: whole number from 1`);
  checkOptional(c, 'catalogEdited', 'boolean', p, errors);
  if (c.catalogChoices !== undefined) {
    if (!isObj(c.catalogChoices)) errors.push(`${p}.catalogChoices: must be an object`);
    else
      for (const [k, v] of Object.entries(c.catalogChoices)) {
        if (!KEY_RE.test(k)) errors.push(`${p}.catalogChoices.${k}: option ids use a-z, 0-9, - and _`);
        if (!Array.isArray(v) || !v.every((x) => typeof x === 'string' && KEY_RE.test(x))) errors.push(`${p}.catalogChoices.${k}: list of choice ids`);
      }
  }
  if (c.catalogId === undefined && (c.catalogRevision !== undefined || c.catalogEdited !== undefined || c.catalogChoices !== undefined)) {
    errors.push(`${p}: catalogRevision, catalogEdited and catalogChoices need catalogId`);
  }
}

export function validateCardsFile(input: unknown): ValidationResult<CardsFile> {
  const errors: string[] = [];
  if (!isObj(input)) return { ok: false, errors: ['cards.json must be a JSON object'] };
  allowedKeys(input, ['version', 'updated', 'pointValuesCents', 'cards', 'merchants'], 'cards.json', errors);
  if (input.version !== 1) errors.push('version: must be 1');
  if (typeof input.updated !== 'string' || !DATE_RE.test(input.updated)) errors.push('updated: must be a YYYY-MM-DD date');

  const pv = input.pointValuesCents;
  if (!isObj(pv) || Object.keys(pv).length === 0) errors.push('pointValuesCents: must be an object with at least one currency');
  else {
    for (const [k, v] of Object.entries(pv)) {
      if (!/^[a-z0-9_]+$/.test(k)) errors.push(`pointValuesCents.${k}: currency names use a-z, 0-9 and _`);
      if (!isNum(v) || v < 0 || v > 100) errors.push(`pointValuesCents.${k}: must be a number from 0 to 100`);
    }
  }

  // An empty list is allowed: a fresh install starts with no cards, and the last card can be removed.
  if (!Array.isArray(input.cards)) errors.push('cards: must be a list');
  else {
    const ids = new Set<string>();
    input.cards.forEach((c, i) => {
      const p = `cards[${i}]`;
      if (!isObj(c)) return void errors.push(`${p}: must be an object`);
      allowedKeys(c, CARD_KEYS, p, errors);
      if (typeof c.id !== 'string' || !/^[a-z0-9][a-z0-9-]{0,40}$/.test(c.id)) errors.push(`${p}.id: lowercase letters, digits and dashes`);
      else if (ids.has(c.id)) errors.push(`${p}.id: duplicate id "${c.id}"`);
      else ids.add(c.id);
      if (typeof c.name !== 'string' || !c.name.trim() || c.name.length > 60) errors.push(`${p}.name: required, at most 60 characters`);
      if (c.shortCode !== undefined && (typeof c.shortCode !== 'string' || !/^[A-Z0-9]{1,4}$/.test(c.shortCode))) errors.push(`${p}.shortCode: 1 to 4 capital letters or digits`);
      if (c.color !== undefined && (typeof c.color !== 'string' || !/^#[0-9A-Fa-f]{6}$/.test(c.color))) errors.push(`${p}.color: must look like #1A4C8B`);
      if (typeof c.network !== 'string' || !NETS.has(c.network)) errors.push(`${p}.network: one of ${NETWORKS.join(', ')}`);
      if (typeof c.currency !== 'string') errors.push(`${p}.currency: required`);
      else if (isObj(pv) && !(c.currency in pv)) errors.push(`${p}.currency: "${c.currency}" has no entry in pointValuesCents`);
      if (!isNum(c.foreignFeePct) || c.foreignFeePct < 0 || c.foreignFeePct > 10) errors.push(`${p}.foreignFeePct: number from 0 to 10`);
      if (!isNum(c.baseRate) || c.baseRate < 0 || c.baseRate > 100) errors.push(`${p}.baseRate: number from 0 to 100`);
      if (c.last4 !== undefined && (typeof c.last4 !== 'string' || !/^\d{4,5}$/.test(c.last4))) errors.push(`${p}.last4: 4 or 5 digits`);
      checkOptional(c, 'enabled', 'boolean', p, errors);
      checkOptional(c, 'note', 'string', p, errors);
      if (c.verify !== undefined && (!Array.isArray(c.verify) || !c.verify.every((x) => typeof x === 'string'))) errors.push(`${p}.verify: list of field names`);
      if (!Array.isArray(c.rules)) errors.push(`${p}.rules: must be a list`);
      else {
        c.rules.forEach((r, j) => {
          const rp = `${p}.rules[${j}]`;
          if (!isObj(r)) return void errors.push(`${rp}: must be an object`);
          checkRule(r, rp, errors);
        });
        checkCapGroups(c.rules, `${p}.rules`, errors);
      }
      checkCatalogFields(c, p, errors);
      if (c.preferredFor !== undefined) {
        if (!Array.isArray(c.preferredFor)) errors.push(`${p}.preferredFor: must be a list`);
        else
          c.preferredFor.forEach((x, j) => {
            const pp = `${p}.preferredFor[${j}]`;
            if (!isObj(x)) return void errors.push(`${pp}: must be an object`);
            allowedKeys(x, ['category', 'reason'], pp, errors);
            if (typeof x.category !== 'string' || !CATS.has(x.category)) errors.push(`${pp}.category: unknown category`);
            if (typeof x.reason !== 'string') errors.push(`${pp}.reason: required text`);
          });
      }
    });
  }

  if (input.merchants !== undefined) {
    if (!Array.isArray(input.merchants)) errors.push('merchants: must be a list');
    else input.merchants.forEach((m, i) => checkMerchant(m, `merchants[${i}]`, errors));
  }

  privacyScan(input, 'cards.json', errors);
  return finish<CardsFile>(errors, input);
}

export function validateMerchantsFile(input: unknown): ValidationResult<MerchantsFile> {
  const errors: string[] = [];
  if (!isObj(input)) return { ok: false, errors: ['merchants.json must be a JSON object'] };
  allowedKeys(input, ['version', 'updated', 'merchants'], 'merchants.json', errors);
  if (input.version !== 1) errors.push('version: must be 1');
  if (typeof input.updated !== 'string' || !DATE_RE.test(input.updated)) errors.push('updated: must be a YYYY-MM-DD date');
  if (!Array.isArray(input.merchants)) errors.push('merchants: must be a list');
  else {
    const seen = new Set<string>();
    input.merchants.forEach((m, i) => {
      checkMerchant(m, `merchants[${i}]`, errors);
      if (isObj(m) && typeof m.match === 'string') {
        const key = m.match.toLowerCase();
        if (seen.has(key)) errors.push(`merchants[${i}].match: duplicate "${m.match}"`);
        seen.add(key);
      }
    });
  }
  privacyScan(input, 'merchants.json', errors);
  return finish<MerchantsFile>(errors, input);
}
