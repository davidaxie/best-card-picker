// ios/scripts/preflight.sh: the TestFlight pre-flight check. It needs only macOS's plutil, so it
// runs here without Xcode. Each broken copy below must make it fail for the right reason.
import { spawnSync } from 'node:child_process';
import { cpSync, existsSync, mkdtempSync, readFileSync, rmSync, writeFileSync } from 'node:fs';
import { tmpdir } from 'node:os';
import { join, resolve } from 'node:path';
import { afterEach, describe, expect, it } from 'vitest';

const ROOT = resolve(__dirname, '..');
const SCRIPT = join(ROOT, 'ios/scripts/preflight.sh');
const canRun = process.platform === 'darwin' && existsSync('/usr/bin/plutil');
/** The build number project.yml sets now, so the tests survive every bump. */
const BUILD = Number(/CURRENT_PROJECT_VERSION: "(\d+)"/.exec(readFileSync(join(ROOT, 'ios/project.yml'), 'utf8'))?.[1]);

function run(args: string[] = [], iosDir?: string) {
  const r = spawnSync('/bin/sh', [SCRIPT, ...args], { env: { ...process.env, ...(iosDir ? { IOS_DIR: iosDir } : {}) }, encoding: 'utf8' });
  return { code: r.status, out: r.stdout + r.stderr };
}

const temps: string[] = [];
afterEach(() => temps.splice(0).forEach((d) => rmSync(d, { recursive: true, force: true })));

/** A copy of ios/ without the Swift package, with one file changed. */
function brokenCopy(file: string, change: (text: string) => string): string {
  const dir = mkdtempSync(join(tmpdir(), 'bcp-preflight-'));
  temps.push(dir);
  cpSync(join(ROOT, 'ios'), dir, { recursive: true, filter: (src) => !/[\\/](Packages|build|DerivedData|\.build)$/.test(src) });
  const before = readFileSync(join(dir, file), 'utf8');
  const after = change(before);
  expect(after, `the test's edit to ${file} must change it`).not.toBe(before);
  writeFileSync(join(dir, file), after);
  return dir;
}

describe.skipIf(!canRun)('ios/scripts/preflight.sh', () => {
  it('passes on the repo as committed (warnings allowed)', () => {
    const r = run();
    expect(r.out).toContain('preflight: 0 failed');
    expect(r.code).toBe(0);
  });
  it('reads the build number from project.yml', () => {
    expect(BUILD).toBeGreaterThan(0);
  });
  it('fails when the build number is not above the last upload', () => {
    const r = run(['--last-uploaded', String(BUILD)]);
    expect(r.code).toBe(1);
    expect(r.out).toContain(`FAIL  build ${BUILD} is not higher than the last upload (${BUILD})`);
  });
  it('fails when an Info.plist hardcodes the build number', () => {
    const dir = brokenCopy('Widget/Info.plist', (t) => t.replace('$(CURRENT_PROJECT_VERSION)', '1'));
    const r = run([], dir);
    expect(r.code).toBe(1);
    expect(r.out).toContain("FAIL  Widget/Info.plist CFBundleVersion is '1'");
  });
  it('fails when project.yml was bumped but the project was not regenerated', () => {
    const dir = brokenCopy('project.yml', (t) => t.replace(`CURRENT_PROJECT_VERSION: "${BUILD}"`, `CURRENT_PROJECT_VERSION: "${BUILD + 1}"`));
    const r = run([], dir);
    expect(r.code).toBe(1);
    expect(r.out).toContain('project.pbxproj still has an old build number');
  });
  it('fails when a target is built for iPad as well as iPhone', () => {
    const dir = brokenCopy('BestCardPicker.xcodeproj/project.pbxproj', (t) => t.replace('TARGETED_DEVICE_FAMILY = 1;', 'TARGETED_DEVICE_FAMILY = "1,2";'));
    const r = run([], dir);
    expect(r.code).toBe(1);
    expect(r.out).toContain('FAIL  a target is built for iPhone and iPad');
  });
  it('fails when a target is built for another device family', () => {
    const dir = brokenCopy('BestCardPicker.xcodeproj/project.pbxproj', (t) => t.replace('TARGETED_DEVICE_FAMILY = 1;', 'TARGETED_DEVICE_FAMILY = "1,2,6";'));
    const r = run([], dir);
    expect(r.code).toBe(1);
    expect(r.out).toContain('TARGETED_DEVICE_FAMILY = "1,2,6"');
  });
  it('fails when a team ID is written into a committed project file', () => {
    const fakeTeam = 'Q'.repeat(5) + '12345'; // made up, built at runtime
    const dir = brokenCopy('project.yml', (t) => t.replace('    CODE_SIGN_STYLE: Automatic', `    CODE_SIGN_STYLE: Automatic\n    DEVELOPMENT_TEAM: ${fakeTeam}`));
    const r = run([], dir);
    expect(r.code).toBe(1);
    expect(r.out).toContain('FAIL  a team ID is written into: project.yml');
  });
  it('fails when a privacy manifest loses the App Group UserDefaults reason', () => {
    const dir = brokenCopy('Widget/PrivacyInfo.xcprivacy', (t) => t.replace('<string>1C8F.1</string>', ''));
    const r = run([], dir);
    expect(r.code).toBe(1);
    expect(r.out).toContain('FAIL  Widget/PrivacyInfo.xcprivacy must declare NSPrivacyAccessedAPICategoryUserDefaults');
  });
  it('fails when a plist does not parse', () => {
    const dir = brokenCopy('App/BestCardPicker.entitlements', (t) => t.replace('</dict>', ''));
    const r = run([], dir);
    expect(r.code).toBe(1);
    expect(r.out).toContain('FAIL  App/BestCardPicker.entitlements does not parse');
  });
});
