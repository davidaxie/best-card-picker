// The privacy rules in PRD.md and PRIVACY.md, checked without a browser so `npm test` enforces
// them on any machine. tests/e2e repeats the manifest checks on a live Chromium and also records
// real network traffic; this file needs neither.
import { execFileSync } from 'node:child_process';
import { mkdtempSync, readFileSync, readdirSync, rmSync, statSync } from 'node:fs';
import { tmpdir } from 'node:os';
import { join, relative, resolve } from 'node:path';
import { afterAll, beforeAll, describe, expect, it } from 'vitest';

const ROOT = resolve(__dirname, '..');
const NETWORK_APIS = /\bfetch\s*\(|XMLHttpRequest|WebSocket|sendBeacon|EventSource|storage\.sync|importScripts/;

function walk(dir: string): string[] {
  return readdirSync(dir).flatMap((f) => (statSync(join(dir, f)).isDirectory() ? walk(join(dir, f)) : [join(dir, f)]));
}
const rel = (f: string) => relative(ROOT, f).split('\\').join('/');

describe('built extension (real build into a temp folder, no browser)', () => {
  let out = '';
  let manifest: Record<string, unknown> & { content_security_policy: { extension_pages: string } };
  beforeAll(() => {
    out = mkdtempSync(join(tmpdir(), 'bcp-privacy-'));
    execFileSync(process.execPath, ['scripts/build.mjs'], { cwd: ROOT, env: { ...process.env, BCP_OUT_DIR: out, BCP_E2E: '' }, stdio: 'pipe' });
    manifest = JSON.parse(readFileSync(join(out, 'manifest.json'), 'utf8'));
  }, 120_000);
  afterAll(() => {
    if (out) rmSync(out, { recursive: true, force: true });
  });

  it('asks only for storage and activeTab; scripting is optional; no host access, no content scripts', () => {
    expect(manifest.manifest_version).toBe(3);
    expect(manifest.permissions).toEqual(['storage', 'activeTab']);
    expect(manifest.optional_permissions).toEqual(['scripting']);
    for (const key of ['host_permissions', 'optional_host_permissions', 'content_scripts', 'externally_connectable', 'web_accessible_resources', 'commands']) {
      expect(manifest[key], key).toBeUndefined();
    }
  });
  it('blocks every connection from extension pages', () => {
    expect(manifest.content_security_policy.extension_pages).toBe("script-src 'self'; object-src 'self'; connect-src 'none'");
  });
  it('ships no network API in any script or page', () => {
    const files = walk(out).filter((f) => /\.(js|html)$/.test(f));
    expect(files.length).toBeGreaterThan(3);
    for (const f of files) expect(readFileSync(f, 'utf8'), rel(f)).not.toMatch(NETWORK_APIS);
  });
});

describe('extension source: nothing happens on a page until the toolbar icon is clicked', () => {
  const sources = walk(join(ROOT, 'src')).filter((f) => f.endsWith('.ts'));
  const sw = readFileSync(join(ROOT, 'src/background/service-worker.ts'), 'utf8');

  it('injects the content script in one place, point(), which only the popup reaches', () => {
    const uses = sources.flatMap((f) => (readFileSync(f, 'utf8').match(/\bexecuteScript\b/g) ?? []).map(() => rel(f)));
    expect(uses).toEqual(['src/background/service-worker.ts']);
    const enclosing = sw.slice(0, sw.indexOf('executeScript')).match(/function\s+\w+/g)?.pop();
    expect(enclosing).toBe('function point');
    // Every call of point() is the answer to the popup's 'point' message.
    const lines = sw.split('\n');
    const callLines = lines.map((l, i) => [l, i] as const).filter(([l]) => /\bpoint\(/.test(l) && !/function point\(/.test(l));
    expect(callLines.length).toBe(1);
    expect(lines[callLines[0]![1] - 1]).toContain("case 'point':");
  });
  it('registers no page or navigation listener that could act on a page by itself', () => {
    for (const f of sources) {
      expect(readFileSync(f, 'utf8'), rel(f)).not.toMatch(/webNavigation|tabs\.onActivated|scripting\.registerContentScripts|declarativeContent|alarms\./);
    }
    const start = sw.indexOf('chrome.tabs.onUpdated.addListener');
    expect(start).toBeGreaterThan(-1);
    const body = sw.slice(start, sw.indexOf('\n});', start));
    expect(body).not.toMatch(/executeScript|sendMessage|setBadge|recommend|decide/); // it only clears cached state
  });
  it('has no network API in the source either', () => {
    for (const f of sources) expect(readFileSync(f, 'utf8'), rel(f)).not.toMatch(NETWORK_APIS);
  });
});

describe('iPhone app source', () => {
  const swift = ['ios/App', 'ios/Widget', 'ios/Shared', 'ios/Packages/BestCardEngine/Sources']
    .flatMap((d) => walk(join(ROOT, d)))
    .filter((f) => f.endsWith('.swift'));

  it('uses no network, iCloud or sync API', () => {
    expect(swift.length).toBeGreaterThan(10);
    const forbidden = /\bURLSession\b|\bURLRequest\b|\bNWConnection\b|\bNWBrowser\b|\bimport\s+(CloudKit|Network|WebKit)\b|NSUbiquitousKeyValueStore|\bCKContainer\b|forUbiquityContainerIdentifier/;
    for (const f of swift) expect(readFileSync(f, 'utf8'), rel(f)).not.toMatch(forbidden);
  });
  it("keeps MapKit's place lookup, the only network use, in one file that Offline mode guards", () => {
    const lookups = /\bMKLocalSearch\b|\bMKLocalPointsOfInterestRequest\b|\bCLGeocoder\b|\bMKDirections\b|\bMKLookAroundSceneRequest\b|\bMKLocalSearchCompleter\b/;
    expect(swift.filter((f) => lookups.test(readFileSync(f, 'utf8'))).map(rel)).toEqual(['ios/App/Location/NearbySearch.swift']);
  });
  it('declares no tracking and no collected data in both privacy manifests', () => {
    for (const f of ['ios/App/PrivacyInfo.xcprivacy', 'ios/Widget/PrivacyInfo.xcprivacy']) {
      const x = readFileSync(join(ROOT, f), 'utf8').replace(/\s+/g, '');
      expect(x, f).toContain('<key>NSPrivacyTracking</key><false/>');
      expect(x, f).toContain('<key>NSPrivacyTrackingDomains</key><array/>');
      expect(x, f).toContain('<key>NSPrivacyCollectedDataTypes</key><array/>');
    }
  });
});

describe('PRIVACY.md', () => {
  it('exists and is linked from the README and the TestFlight steps', () => {
    const policy = readFileSync(join(ROOT, 'PRIVACY.md'), 'utf8');
    expect(policy).toContain("connect-src 'none'");
    expect(policy).toContain('Offline mode');
    expect(readFileSync(join(ROOT, 'README.md'), 'utf8')).toContain('(PRIVACY.md)');
    expect(readFileSync(join(ROOT, 'ios/TESTFLIGHT.md'), 'utf8')).toContain('/blob/main/PRIVACY.md');
  });
});

describe('no card numbers in the repository', () => {
  // 13 to 19 digits (spaces or dashes allowed between), an issuer's first digit (3 to 6) and a valid
  // Luhn check digit: what a real card number looks like. Card-shaped test inputs are built at
  // runtime from digits that fail this test.
  const CARD_SHAPED = /(?<![0-9A-Za-z.])(?:\d[ -]?){12,18}\d(?![0-9A-Za-z])/g;
  const luhn = (d: string) =>
    [...d].reverse().reduce((s, ch, i) => {
      let n = Number(ch);
      if (i % 2) n = n * 2 > 9 ? n * 2 - 9 : n * 2;
      return s + n;
    }, 0) % 10 === 0;
  const realLooking = (text: string) =>
    [...text.matchAll(CARD_SHAPED)].map((m) => m[0].replace(/[ -]/g, '')).filter((d) => d.length >= 13 && d.length <= 19 && /^[3-6]/.test(d) && luhn(d));

  it('the check itself works', () => {
    const shaped = ['4', '1'.repeat(15)].join(''); // a well-known test number, built at runtime
    expect(realLooking(`x ${shaped} y`)).toHaveLength(1);
    expect(realLooking('0000 0000 0000 0000')).toHaveLength(0);
    expect(realLooking('2026-12-03 capUsdPerYear 50000')).toHaveLength(0);
  });
  it('no tracked text file holds one', () => {
    const files = execFileSync('git', ['ls-files', '-z'], { cwd: ROOT }).toString().split('\0').filter(Boolean);
    const hits: string[] = [];
    for (const f of files) {
      let text: string;
      try {
        const buf = readFileSync(join(ROOT, f));
        if (buf.includes(0)) continue; // binary
        text = buf.toString('utf8');
      } catch {
        continue; // listed but not on disk (for example a deleted file not yet committed)
      }
      for (const d of realLooking(text)) hits.push(`${f}: ${d.slice(0, 2)}...${d.slice(-2)} (${d.length} digits)`);
    }
    expect(hits).toEqual([]);
  });
});
