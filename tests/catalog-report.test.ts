// scripts/catalog-report.mjs (PRD 9.5): the quarterly refresh report and its release check.
import { spawnSync } from 'node:child_process';
import { mkdtempSync, readFileSync, rmSync, writeFileSync } from 'node:fs';
import { tmpdir } from 'node:os';
import { join, resolve } from 'node:path';
import { afterAll, describe, expect, it } from 'vitest';

const ROOT = resolve(__dirname, '..');
const SCRIPT = join(ROOT, 'scripts/catalog-report.mjs');
const CATALOG = join(ROOT, 'data/catalog.json');
const dir = mkdtempSync(join(tmpdir(), 'catalog-report-'));
afterAll(() => rmSync(dir, { recursive: true, force: true }));

interface Report {
  nextQuarter: string;
  ages: { catalogId: string; days: number }[];
  verify: { catalogId: string; field: string; scored: boolean }[];
  rotating: { catalogId: string; missingNext: boolean }[];
  dated: { catalogId: string; kind: string; date: string; what: string }[];
  statuses: { catalogId: string; status: string }[];
  revisions: Record<'bumped' | 'added' | 'removed' | 'unbumped' | 'lowered' | 'notesOnly', { catalogId: string }[]>;
  blockers: string[];
  reminders: string[];
}

function run(args: string[]): { status: number | null; report: Report | null; stdout: string; stderr: string } {
  const r = spawnSync(process.execPath, [SCRIPT, ...args], { encoding: 'utf8' });
  let report: Report | null = null;
  if (args.includes('--json')) report = JSON.parse(r.stdout) as Report;
  return { status: r.status, report, stdout: r.stdout, stderr: r.stderr };
}

function write(name: string, value: unknown): string {
  const file = join(dir, name);
  writeFileSync(file, JSON.stringify(value));
  return file;
}

const catalog = JSON.parse(readFileSync(CATALOG, 'utf8'));
const same = write('same.json', catalog);

describe('catalog report', () => {
  it('reports the shipped catalog with no blockers', () => {
    const { status, report } = run(['--today', '2026-12-10', '--base-file', same, '--json', '--check']);
    expect(status).toBe(0);
    expect(report!.blockers).toEqual([]);
    expect(report!.nextQuarter).toBe('2027-q1');
    expect(report!.ages).toHaveLength(56);
    expect(report!.rotating).toEqual([
      { catalogId: 'chase-freedom-flex', name: 'Chase Freedom Flex', quarters: ['2026-q4', '2027-q1'], missingNext: false },
      { catalogId: 'discover-it-cash-back', name: 'Discover it Cash Back', quarters: ['2026-q4', '2027-q1'], missingNext: false },
    ]);
    expect(report!.statuses.map((s) => s.catalogId).sort()).toEqual(['amex-green', 'citi-custom-cash']);
    expect(report!.dated).toContainEqual({ catalogId: 'citi-aa-platinum', what: 'annual fee $150', kind: 'starts', date: '2027-01-24' });
    expect(report!.verify).toContainEqual({ catalogId: 'capital-one-venture', status: 'open', field: 'network', scored: true });
  });

  it('later in the season: stale cards, a missing quarter and ended rules are reminders, not blockers', () => {
    const { status, report } = run(['--today', '2027-04-20', '--base-file', same, '--json', '--check']);
    expect(status).toBe(0);
    expect(report!.nextQuarter).toBe('2027-q3');
    expect(report!.rotating.every((r) => r.missingNext)).toBe(true);
    expect(report!.ages[0]!.days).toBe(131);
    expect(report!.reminders).toContain('chase-freedom-flex: add 2027-q3 rotating categories once the issuer publishes them');
    expect(report!.reminders).toContain('discover-it-cash-back: Jan–Mar 2027 ended 2027-03-31; remove it');
    expect(report!.reminders.some((m) => m.includes('checked 131 days ago'))).toBe(true);
  });

  it('--check fails when earn data changes without a revision bump, a revision goes down, or an entry is removed', () => {
    const next = structuredClone(catalog);
    const gold = next.cards.find((e: { catalogId: string }) => e.catalogId === 'amex-gold');
    gold.card.rules[0].rate = 5; // changed, not bumped
    const csp = next.cards.find((e: { catalogId: string }) => e.catalogId === 'chase-sapphire-preferred');
    csp.card.baseRate = 1.5;
    csp.revision = 2; // changed and bumped: fine
    const flex = next.cards.find((e: { catalogId: string }) => e.catalogId === 'chase-freedom-flex');
    flex.source.checkedOn = '2026-12-12'; // a re-check alone needs no bump
    const ihg = next.cards.find((e: { catalogId: string }) => e.catalogId === 'ihg-premier');
    ihg.card.rules[0].note = 'Reworded'; // nor does a note
    const base = structuredClone(catalog);
    base.cards.find((e: { catalogId: string }) => e.catalogId === 'apple-card').revision = 3; // now lower
    next.cards = next.cards.filter((e: { catalogId: string }) => e.catalogId !== 'citi-custom-cash');
    const { status, report } = run(['--today', '2026-12-10', '--catalog', write('next.json', next), '--base-file', write('base.json', base), '--json', '--check']);
    expect(status).toBe(1);
    expect(report!.revisions.bumped).toEqual([{ catalogId: 'chase-sapphire-preferred', from: 1, to: 2, changed: ['card'] }]);
    expect(report!.revisions.notesOnly).toEqual([{ catalogId: 'ihg-premier' }]);
    expect(report!.blockers).toEqual([
      'amex-gold: card changed but revision is still 1',
      'apple-card: revision went down from 3 to 1',
      'citi-custom-cash: removed. Keep it and mark it discontinued instead (PRD 9.4)',
    ]);
  });

  it('prints a readable report, and rejects unknown options', () => {
    const { status, stdout } = run(['--today', '2026-12-10', '--base-file', same]);
    expect(status).toBe(0);
    expect(stdout).toContain('Card catalog report for 2026-12-10');
    expect(stdout).toContain('Rotating categories (next quarter 2027-q1)');
    const bad = run(['--nope']);
    expect(bad.status).toBe(2);
    expect(bad.stderr).toContain('Unknown option --nope');
  });
});
