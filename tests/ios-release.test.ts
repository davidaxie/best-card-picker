import { readFileSync } from 'node:fs';
import { describe, expect, it } from 'vitest';

// Checks on the iPhone project that matter at upload time and can't be caught
// without Xcode. Plists are read as text: no plutil, so this runs anywhere.
const read = (p: string) => readFileSync(new URL(`../ios/${p}`, import.meta.url), 'utf8');
const plistString = (xml: string, key: string) =>
  new RegExp(`<key>${key}</key>\\s*<string>([^<]*)</string>`).exec(xml)?.[1];

describe('iPhone release config', () => {
  it('both Info.plists take their version numbers from the build settings', () => {
    for (const target of ['App', 'Widget']) {
      const plist = read(`${target}/Info.plist`);
      expect(plistString(plist, 'CFBundleVersion'), target).toBe('$(CURRENT_PROJECT_VERSION)');
      expect(plistString(plist, 'CFBundleShortVersionString'), target).toBe('$(MARKETING_VERSION)');
    }
  });

  it('project.yml maps them for both targets, so xcodegen generate keeps them', () => {
    const yml = read('project.yml');
    expect(yml.match(/CFBundleVersion: "\$\(CURRENT_PROJECT_VERSION\)"/g)).toHaveLength(2);
    expect(yml.match(/CFBundleShortVersionString: "\$\(MARKETING_VERSION\)"/g)).toHaveLength(2);
    expect(yml).toMatch(/CURRENT_PROJECT_VERSION: "\d+"/);
  });

  it('the app and the widget each ship a privacy manifest declaring UserDefaults', () => {
    for (const target of ['App', 'Widget']) {
      const manifest = read(`${target}/PrivacyInfo.xcprivacy`);
      expect(manifest, target).toContain('<string>NSPrivacyAccessedAPICategoryUserDefaults</string>');
      expect(manifest, target).toContain('<string>CA92.1</string>');
      expect(manifest, target).toContain('<string>1C8F.1</string>');
      expect(manifest, target).toMatch(/<key>NSPrivacyTracking<\/key>\s*<false\/>/);
    }
    const pbxproj = read('BestCardPicker.xcodeproj/project.pbxproj');
    expect(pbxproj.match(/\/\* PrivacyInfo\.xcprivacy in Resources \*\/ = \{isa = PBXBuildFile/g)).toHaveLength(2);
  });
});
