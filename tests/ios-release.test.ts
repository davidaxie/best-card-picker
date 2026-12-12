import { readFileSync, readdirSync } from 'node:fs';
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

describe('iPhone App Review rules', () => {
  it('declares no background location mode (2.5.4): CLMonitor relaunches the app without it', () => {
    expect(read('App/Info.plist')).not.toContain('<key>UIBackgroundModes</key>');
    expect(read('project.yml')).not.toMatch(/^\s*UIBackgroundModes:/m);
  });

  it('asks for "Always" location only for saved place alerts (5.1.1, 5.1.5)', () => {
    // The request itself, the Saved place alerts switch, and the monitor's
    // Always session, which it holds only while alerts are on.
    const asksForAlways = /requestAlways\(\)|requestAlwaysAuthorization\(\)|authorization: \.always/;
    const files = readdirSync(new URL('../ios/App/', import.meta.url), { recursive: true, encoding: 'utf8' })
      .filter((f) => f.endsWith('.swift') && asksForAlways.test(read(`App/${f}`)))
      .sort();
    expect(files).toEqual(['Location/LocationService.swift', 'Location/PlaceMonitor.swift', 'Views/SavedPlacesView.swift']);
  });

  it('gives the Time Sensitive arrival alerts their entitlement, in the app only', () => {
    expect(read('App/Notifications.swift')).toContain('content.interruptionLevel = .timeSensitive');
    expect(read('App/BestCardPicker.entitlements')).toMatch(
      /<key>com\.apple\.developer\.usernotifications\.time-sensitive<\/key>\s*<true\/>/,
    );
    expect(read('Widget/BestCardWidget.entitlements')).not.toContain('time-sensitive');
  });

  it('says in both location prompts that Apple Maps sends your location to Apple', () => {
    const plist = read('App/Info.plist');
    for (const key of ['NSLocationWhenInUseUsageDescription', 'NSLocationAlwaysAndWhenInUseUsageDescription']) {
      const prompt = plistString(plist, key);
      expect(prompt, key).toContain('Apple Maps lookups send your location to Apple; turn on Offline mode to stop them.');
      expect(prompt, key).not.toContain('MapKit');   // the framework name, not a word people know
    }
  });
});
