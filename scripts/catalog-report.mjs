#!/usr/bin/env node
// Card catalog report for the quarterly refresh (PRD 9.3, 9.5). Dev-time only:
// it reads data/catalog.json and git, and never touches the network.
//
//   node scripts/catalog-report.mjs                 report for today, revisions against HEAD
//   node scripts/catalog-report.mjs --today 2027-03-01 --base origin/main
//   node scripts/catalog-report.mjs --check         also exit 1 on release blockers
//   node scripts/catalog-report.mjs --json          machine-readable (used by the tests)
//
// --catalog <file> and --base-file <file> read files instead of data/catalog.json and git.
import { execFileSync } from 'node:child_process';
import { readFileSync } from 'node:fs';
import { dirname, join } from 'node:path';
import { fileURLToPath } from 'node:url';

const ROOT = join(dirname(fileURLToPath(import.meta.url)), '..');
const STALE_DAYS = 120; // the apps' "may be out of date" label (Q9)
const SOON_DAYS = 45;
/** Entry fields that hold what a card earns (PRD 9.4); earnView says which parts of them count. */
const SCORED_KEYS = ['card', 'options', 'quarters'];
/** Card fields the engine scores, for the verify release gate (PRD 9.2). */
const SCORED_FIELDS = new Set(['network', 'currency', 'foreignFeePct', 'baseRate', 'rules', 'preferredFor', 'quarters', 'options']);

function parseArgs(argv) {
  const opts = { today: localToday(), base: 'HEAD', baseFile: null, catalog: join(ROOT, 'data/catalog.json'), check: false, json: false };
  for (let i = 0; i < argv.length; i++) {
    const a = argv[i];
    const value = () => {
      const v = argv[++i];
      if (v === undefined) throw new Error(`${a} needs a value`);
      return v;
    };
    if (a === '--today') opts.today = value();
    else if (a === '--base') opts.base = value();
    else if (a === '--base-file') opts.baseFile = value();
    else if (a === '--catalog') opts.catalog = value();
    else if (a === '--check') opts.check = true;
    else if (a === '--json') opts.json = true;
    else throw new Error(`Unknown option ${a}. See the top of scripts/catalog-report.mjs.`);
  }
  if (!/^\d{4}-\d{2}-\d{2}$/.test(opts.today)) throw new Error('--today must be YYYY-MM-DD');
  return opts;
}

function localToday() {
  const d = new Date();
  return `${d.getFullYear()}-${String(d.getMonth() + 1).padStart(2, '0')}-${String(d.getDate()).padStart(2, '0')}`;
}

const dayNumber = (d) => Date.UTC(Number(d.slice(0, 4)), Number(d.slice(5, 7)) - 1, Number(d.slice(8, 10))) / 86_400_000;
const daysBetween = (from, to) => Math.round(dayNumber(to) - dayNumber(from));

/** "2027-q1" for the quarter after the one `today` is in. */
export function nextQuarterId(today) {
  const year = Number(today.slice(0, 4));
  const q = Math.floor((Number(today.slice(5, 7)) - 1) / 3) + 1;
  return q === 4 ? `${year + 1}-q1` : `${year}-q${q + 1}`;
}

/** Canonical JSON (sorted keys), so key order never counts as a change. */
function canonical(value) {
  if (Array.isArray(value)) return `[${value.map(canonical).join(',')}]`;
  if (value && typeof value === 'object') {
    return `{${Object.keys(value)
      .sort()
      .filter((k) => value[k] !== undefined)
      .map((k) => `${JSON.stringify(k)}:${canonical(value[k])}`)
      .join(',')}}`;
  }
  return JSON.stringify(value);
}

/** A rule's earn fields, as ruleKey in src/engine/catalog.ts reads them: no note, no verify flag. */
function ruleEarn(r) {
  return JSON.stringify([r.category, r.rate, r.capUsdPerYear ?? null, r.capPeriod ?? 'year', r.capGroup ?? null, r.usOnly === true, r.from ?? null, r.until ?? null]);
}

const rulesEarn = (rules) => (rules ?? []).map(ruleEarn).sort();
const perksEarn = (perks) => (perks ?? []).map((p) => p.category).sort();

/**
 * What a card already added would pick differently, part by part. A change
 * here needs a revision bump so holders are asked to update. Notes, verify
 * flags, perk reasons and labels don't count, and neither does adding or
 * removing a quarter: holders turn quarters on themselves, and rules of a
 * quarter they turned on end on their own date. `shared` limits the quarters
 * to the ids both catalogs have.
 */
function earnView(e, shared) {
  const { network, currency, foreignFeePct, baseRate, rules, preferredFor } = e.card;
  return {
    card: canonical({ network, currency, foreignFeePct, baseRate, rules: rulesEarn(rules), perks: perksEarn(preferredFor) }),
    options: canonical(
      (e.options ?? []).map((o) => ({
        id: o.id,
        pick: o.pick ?? 1,
        default: [...(o.default ?? [])].sort(),
        choices: o.choices.map((c) => ({ id: c.id, rules: rulesEarn(c.addRules), set: c.set, perks: perksEarn(c.addPreferredFor) })),
      })),
    ),
    quarters: canonical((e.quarters ?? []).filter((q) => shared.has(q.id)).map((q) => ({ id: q.id, from: q.from, until: q.until, rules: rulesEarn(q.rules) }))),
  };
}

/** Every rule of an entry with where it sits: the card, an option's choice, or a quarter. */
function allRules(e) {
  return [
    ...e.card.rules.map((r, i) => ({ r, where: `rules[${i}]` })),
    ...(e.options ?? []).flatMap((o) => o.choices.flatMap((c) => (c.addRules ?? []).map((r, i) => ({ r, where: `options ${o.id}/${c.id} rules[${i}]` })))),
    ...(e.quarters ?? []).flatMap((q) => q.rules.map((r, i) => ({ r, where: `quarters ${q.id} rules[${i}]` }))),
  ];
}

/**
 * The report as data. `base` is the previous catalog (or null when there is
 * none, e.g. the file is new in this branch).
 */
export function buildReport(catalog, base, today) {
  const cards = catalog.cards;
  const name = (e) => e.card.name;

  const ages = cards
    .map((e) => ({ catalogId: e.catalogId, name: name(e), checkedOn: e.source.checkedOn, days: daysBetween(e.source.checkedOn, today) }))
    .sort((a, b) => b.days - a.days || a.catalogId.localeCompare(b.catalogId));

  const verify = [];
  for (const e of cards) {
    for (const field of e.verify ?? []) verify.push({ catalogId: e.catalogId, status: e.status, field, scored: SCORED_FIELDS.has(field) });
    for (const { r, where } of allRules(e)) {
      if (r.verify) verify.push({ catalogId: e.catalogId, status: e.status, field: `${where} ${r.category}`, scored: true });
    }
  }

  const next = nextQuarterId(today);
  const rotating = cards
    .filter((e) => e.quarters?.length && e.status !== 'discontinued')
    .map((e) => ({ catalogId: e.catalogId, name: name(e), quarters: e.quarters.map((q) => q.id), missingNext: !e.quarters.some((q) => q.id === next) }));

  const dated = [];
  const soon = (d) => d && daysBetween(today, d) >= 0 && daysBetween(today, d) <= SOON_DAYS;
  const ended = (d) => d && d < today;
  for (const e of cards) {
    for (const { r } of allRules(e)) {
      const what = `${r.category} ${r.rate}x`;
      if (soon(r.from)) dated.push({ catalogId: e.catalogId, what, kind: 'starts', date: r.from });
      if (soon(r.until)) dated.push({ catalogId: e.catalogId, what, kind: 'ends', date: r.until });
      if (ended(r.until)) dated.push({ catalogId: e.catalogId, what, kind: 'ended', date: r.until });
    }
    for (const q of e.quarters ?? []) {
      if (soon(q.activateBy)) dated.push({ catalogId: e.catalogId, what: `${q.label} activation`, kind: 'deadline', date: q.activateBy });
      if (soon(q.until)) dated.push({ catalogId: e.catalogId, what: q.label, kind: 'ends', date: q.until });
      if (ended(q.until)) dated.push({ catalogId: e.catalogId, what: q.label, kind: 'ended', date: q.until });
    }
    if (e.feeChange && soon(e.feeChange.from)) dated.push({ catalogId: e.catalogId, what: `annual fee $${e.feeChange.annualFeeUsd}`, kind: 'starts', date: e.feeChange.from });
  }
  dated.sort((a, b) => a.date.localeCompare(b.date) || a.catalogId.localeCompare(b.catalogId));

  const statuses = cards
    .filter((e) => e.status !== 'open')
    .map((e) => ({ catalogId: e.catalogId, name: name(e), status: e.status, replacedBy: e.replacedBy ?? null, replacedOn: e.replacedOn ?? null }));

  const revisions = { bumped: [], added: [], removed: [], unbumped: [], lowered: [], textOnly: [] };
  if (base) {
    const before = new Map(base.cards.map((e) => [e.catalogId, e]));
    const ids = new Set(cards.map((e) => e.catalogId));
    for (const e of cards) {
      const old = before.get(e.catalogId);
      if (!old) {
        revisions.added.push({ catalogId: e.catalogId, revision: e.revision });
        continue;
      }
      const shared = new Set((e.quarters ?? []).map((q) => q.id).filter((id) => old.quarters?.some((q) => q.id === id)));
      const now = earnView(e, shared);
      const then = earnView(old, shared);
      const changed = SCORED_KEYS.filter((k) => now[k] !== then[k]);
      const text = SCORED_KEYS.some((k) => canonical(e[k]) !== canonical(old[k]));
      if (e.revision > old.revision) revisions.bumped.push({ catalogId: e.catalogId, from: old.revision, to: e.revision, changed });
      else if (e.revision < old.revision) revisions.lowered.push({ catalogId: e.catalogId, from: old.revision, to: e.revision });
      else if (changed.length) revisions.unbumped.push({ catalogId: e.catalogId, revision: e.revision, changed });
      else if (text) revisions.textOnly.push({ catalogId: e.catalogId }); // new holders get it; no Update prompt
    }
    for (const id of before.keys()) if (!ids.has(id)) revisions.removed.push({ catalogId: id });
  }

  const blockers = [
    ...revisions.unbumped.map((r) => `${r.catalogId}: ${r.changed.join(', ')} changed but revision is still ${r.revision}`),
    ...revisions.lowered.map((r) => `${r.catalogId}: revision went down from ${r.from} to ${r.to}`),
    ...revisions.removed.map((r) => `${r.catalogId}: removed. Keep it and mark it discontinued instead (PRD 9.4)`),
  ];
  const reminders = [
    ...rotating.filter((r) => r.missingNext).map((r) => `${r.catalogId}: add ${next} rotating categories once the issuer publishes them`),
    ...verify.filter((v) => v.scored && v.status === 'open').map((v) => `${v.catalogId}: "${v.field}" is not confirmed; list it in the release notes (PRD 9.2)`),
    ...ages.filter((a) => a.days > STALE_DAYS).map((a) => `${a.catalogId}: checked ${a.days} days ago; the apps now say "may be out of date"`),
    ...dated.filter((d) => d.kind === 'ended').map((d) => `${d.catalogId}: ${d.what} ended ${d.date}; remove it`),
  ];

  return { today, updated: catalog.updated, cardCount: cards.length, nextQuarter: next, ages, verify, rotating, dated, statuses, revisions, hasBase: !!base, blockers, reminders };
}

function printReport(r) {
  const out = [];
  const section = (title) => out.push('', title, '-'.repeat(title.length));
  out.push(`Card catalog report for ${r.today} (catalog updated ${r.updated}, ${r.cardCount} cards)`);

  section(`Checked on (oldest first; over ${STALE_DAYS} days shows "may be out of date")`);
  for (const a of r.ages.slice(0, 10)) out.push(`  ${a.checkedOn}  ${String(a.days).padStart(4)} days  ${a.catalogId}${a.days > STALE_DAYS ? '  STALE' : ''}`);
  if (r.ages.length > 10) out.push(`  ... ${r.ages.length - 10} more, all checked within ${r.ages[10].days} days`);

  section('Not confirmed with the issuer (verify flags)');
  if (!r.verify.length) out.push('  none');
  for (const v of r.verify) out.push(`  ${v.catalogId}: ${v.field}${v.scored ? ' (scored)' : ''}${v.status === 'open' ? '' : ` [${v.status}]`}`);

  section(`Rotating categories (next quarter ${r.nextQuarter})`);
  if (!r.rotating.length) out.push('  none');
  for (const c of r.rotating) out.push(`  ${c.catalogId}: ${c.quarters.join(', ')}${c.missingNext ? `  MISSING ${r.nextQuarter}` : ''}`);

  section(`Dated rules: started or ending within ${SOON_DAYS} days, and ended`);
  if (!r.dated.length) out.push('  none');
  for (const d of r.dated) out.push(`  ${d.date}  ${d.kind.padEnd(8)} ${d.catalogId}: ${d.what}`);

  section('Closed to new applicants and discontinued');
  if (!r.statuses.length) out.push('  none');
  for (const s of r.statuses) out.push(`  ${s.catalogId}: ${s.status}${s.replacedBy ? ` -> ${s.replacedBy}${s.replacedOn ? ` on ${s.replacedOn}` : ''}` : ''}`);

  section('Revisions compared with the base');
  if (!r.hasBase) out.push('  no base catalog (new file?)');
  else {
    const { bumped, added, removed, unbumped, lowered, textOnly } = r.revisions;
    if (![bumped, added, removed, unbumped, lowered, textOnly].some((x) => x.length)) out.push('  no changes');
    for (const b of bumped) out.push(`  bumped   ${b.catalogId}: ${b.from} -> ${b.to}${b.changed.length ? ` (${b.changed.join(', ')})` : ' (no scored change: was a bump needed?)'}`);
    for (const a of added) out.push(`  added    ${a.catalogId} (revision ${a.revision})`);
    for (const u of unbumped) out.push(`  NOT BUMPED ${u.catalogId}: ${u.changed.join(', ')} changed`);
    for (const l of lowered) out.push(`  LOWERED  ${l.catalogId}: ${l.from} -> ${l.to}`);
    for (const x of removed) out.push(`  REMOVED  ${x.catalogId}`);
    for (const n of textOnly) out.push(`  text     ${n.catalogId}: notes, flags, labels or quarters changed, not earn rates (no bump needed; cards already added keep the old text)`);
  }

  section('To do');
  if (!r.blockers.length && !r.reminders.length) out.push('  nothing');
  for (const b of r.blockers) out.push(`  BLOCKER  ${b}`);
  for (const m of r.reminders) out.push(`  - ${m}`);
  return out.join('\n');
}

function readBase(opts) {
  if (opts.baseFile) return JSON.parse(readFileSync(opts.baseFile, 'utf8'));
  try {
    const text = execFileSync('git', ['show', `${opts.base}:data/catalog.json`], { cwd: ROOT, encoding: 'utf8', stdio: ['ignore', 'pipe', 'ignore'] });
    return JSON.parse(text);
  } catch {
    return null; // not in git yet at that ref
  }
}

function main() {
  let opts;
  try {
    opts = parseArgs(process.argv.slice(2));
  } catch (err) {
    console.error(err.message);
    process.exit(2);
  }
  const report = buildReport(JSON.parse(readFileSync(opts.catalog, 'utf8')), readBase(opts), opts.today);
  console.log(opts.json ? JSON.stringify(report, null, 2) : printReport(report));
  if (opts.check && report.blockers.length) process.exit(1);
}

if (process.argv[1] && fileURLToPath(import.meta.url) === process.argv[1]) main();
