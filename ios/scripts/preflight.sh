#!/bin/sh
# TestFlight pre-flight: checks the things that make an upload fail or leak
# something, without Xcode (macOS's own plutil is enough). Read-only.
#
#   ios/scripts/preflight.sh                      # before the first archive
#   ios/scripts/preflight.sh --last-uploaded 3    # before each later upload
#
# Exit 1 if any check FAILs. WARN lines don't block the upload, but read them.
# IOS_DIR overrides the ios/ folder (the tests point it at a broken copy).
set -u

IOS_DIR="${IOS_DIR:-$(cd "$(dirname "$0")/.." && pwd)}"
LAST_UPLOADED=""
while [ $# -gt 0 ]; do
  case "$1" in
    --last-uploaded) LAST_UPLOADED="${2:-}"; shift 2 ;;
    -h|--help) sed -n '2,9p' "$0"; exit 0 ;;
    *) echo "preflight: unknown argument $1" >&2; exit 2 ;;
  esac
done

fails=0
warns=0
ok()   { echo "ok    $1"; }
fail() { echo "FAIL  $1"; fails=$((fails + 1)); }
warn() { echo "WARN  $1"; warns=$((warns + 1)); }

APP_PLIST="$IOS_DIR/App/Info.plist"
WIDGET_PLIST="$IOS_DIR/Widget/Info.plist"
APP_PRIVACY="$IOS_DIR/App/PrivacyInfo.xcprivacy"
WIDGET_PRIVACY="$IOS_DIR/Widget/PrivacyInfo.xcprivacy"
APP_ENT="$IOS_DIR/App/BestCardPicker.entitlements"
WIDGET_ENT="$IOS_DIR/Widget/BestCardWidget.entitlements"
PBXPROJ="$IOS_DIR/BestCardPicker.xcodeproj/project.pbxproj"
SPEC="$IOS_DIR/project.yml"

value() { plutil -extract "$2" raw -o - "$1" 2>/dev/null; }

if ! command -v plutil >/dev/null 2>&1; then
  echo "preflight: plutil not found (it ships with macOS)." >&2
  exit 2
fi

# 1. Every plist-format file parses.
for f in "$APP_PLIST" "$WIDGET_PLIST" "$APP_PRIVACY" "$WIDGET_PRIVACY" "$APP_ENT" "$WIDGET_ENT"; do
  name="${f#"$IOS_DIR"/}"
  if [ ! -f "$f" ]; then fail "$name is missing"
  elif plutil -lint -s "$f" >/dev/null 2>&1; then ok "$name parses"
  else fail "$name does not parse: $(plutil -lint "$f" 2>&1 | tail -1)"
  fi
done

# 2. Version numbers come from project.yml, and the project was regenerated after a bump.
spec_setting() { sed -n "s/^    $1: \"\{0,1\}\([^\"]*\)\"\{0,1\}[[:space:]]*$/\1/p" "$SPEC" | head -1; }
BUILD="$(spec_setting CURRENT_PROJECT_VERSION)"
MARKETING="$(spec_setting MARKETING_VERSION)"
case "$BUILD" in
  ''|*[!0-9]*|0) fail "project.yml CURRENT_PROJECT_VERSION must be a whole number above 0 (found '$BUILD')" ;;
  *) ok "project.yml build number $BUILD, version $MARKETING" ;;
esac
echo "$MARKETING" | grep -Eq '^[0-9]+(\.[0-9]+){0,2}$' || fail "project.yml MARKETING_VERSION '$MARKETING' is not like 1.0 or 1.0.1"
for f in "$APP_PLIST" "$WIDGET_PLIST"; do
  name="${f#"$IOS_DIR"/}"
  [ -f "$f" ] || continue
  [ "$(value "$f" CFBundleVersion)" = '$(CURRENT_PROJECT_VERSION)' ] \
    && ok "$name CFBundleVersion follows CURRENT_PROJECT_VERSION" \
    || fail "$name CFBundleVersion is '$(value "$f" CFBundleVersion)', not \$(CURRENT_PROJECT_VERSION): a bump in project.yml would not reach the build"
  [ "$(value "$f" CFBundleShortVersionString)" = '$(MARKETING_VERSION)' ] \
    && ok "$name CFBundleShortVersionString follows MARKETING_VERSION" \
    || fail "$name CFBundleShortVersionString is '$(value "$f" CFBundleShortVersionString)', not \$(MARKETING_VERSION)"
done
if [ -f "$PBXPROJ" ]; then
  stale="$(grep -E 'CURRENT_PROJECT_VERSION = ' "$PBXPROJ" | grep -v "CURRENT_PROJECT_VERSION = $BUILD;" | head -1)"
  [ -z "$stale" ] && ok "project.pbxproj build number matches project.yml" \
    || fail "project.pbxproj still has an old build number ($(echo "$stale" | tr -d '\t ')): run 'cd ios && xcodegen generate' and commit"
  stale="$(grep -E 'MARKETING_VERSION = ' "$PBXPROJ" | grep -v "MARKETING_VERSION = $MARKETING;" | head -1)"
  [ -z "$stale" ] || fail "project.pbxproj MARKETING_VERSION differs from project.yml: run 'cd ios && xcodegen generate'"
else
  fail "BestCardPicker.xcodeproj/project.pbxproj is missing"
fi
if [ -n "$LAST_UPLOADED" ]; then
  case "$LAST_UPLOADED" in
    *[!0-9]*) fail "--last-uploaded needs a whole number" ;;
    *) if [ -n "$BUILD" ] && [ "$BUILD" -gt "$LAST_UPLOADED" ] 2>/dev/null; then ok "build $BUILD is higher than the last upload ($LAST_UPLOADED)"
       else fail "build $BUILD is not higher than the last upload ($LAST_UPLOADED): App Store Connect would reject it as a duplicate. Bump CURRENT_PROJECT_VERSION in project.yml, then xcodegen generate"
       fi ;;
  esac
else
  warn "no --last-uploaded given: fine for the first upload; later, pass the last build number TestFlight shows"
fi

# 3. Export compliance answer and privacy manifests.
[ "$(value "$APP_PLIST" ITSAppUsesNonExemptEncryption)" = "false" ] \
  && ok "ITSAppUsesNonExemptEncryption is false (no export compliance question)" \
  || fail "App/Info.plist needs ITSAppUsesNonExemptEncryption = false"
for f in "$APP_PRIVACY" "$WIDGET_PRIVACY"; do
  name="${f#"$IOS_DIR"/}"
  [ -f "$f" ] || continue
  [ "$(value "$f" NSPrivacyTracking)" = "false" ] || fail "$name: NSPrivacyTracking must be false"
  if grep -q 'NSPrivacyAccessedAPICategoryUserDefaults' "$f" && grep -q 'CA92.1' "$f" && grep -q '1C8F.1' "$f"; then
    ok "$name declares UserDefaults (CA92.1, 1C8F.1)"
  else
    fail "$name must declare NSPrivacyAccessedAPICategoryUserDefaults with CA92.1 and 1C8F.1 (ITMS-91053)"
  fi
done
if [ -f "$PBXPROJ" ]; then
  n="$(grep -c 'PrivacyInfo.xcprivacy in Resources \*/,' "$PBXPROJ")"
  [ "$n" -ge 2 ] && ok "both privacy manifests are copied into the build" \
    || fail "project.pbxproj copies $n privacy manifest(s) into the build, expected 2: run xcodegen generate"
fi

# 4. Bundle IDs and the App Group agree everywhere.
APP_ID="$(sed -n 's/^[[:space:]]*PRODUCT_BUNDLE_IDENTIFIER: //p' "$SPEC" | head -1)"
if [ -z "$APP_ID" ]; then
  fail "project.yml has no PRODUCT_BUNDLE_IDENTIFIER"
else
  grep -q "PRODUCT_BUNDLE_IDENTIFIER = $APP_ID;" "$PBXPROJ" 2>/dev/null && grep -q "PRODUCT_BUNDLE_IDENTIFIER = $APP_ID.widget;" "$PBXPROJ" 2>/dev/null \
    && ok "bundle IDs $APP_ID and $APP_ID.widget" \
    || fail "project.pbxproj must use $APP_ID and $APP_ID.widget: run xcodegen generate"
  GROUP="group.$APP_ID"
  for f in "$APP_ENT" "$WIDGET_ENT" "$IOS_DIR/Shared/SharedConstants.swift"; do
    grep -q "$GROUP" "$f" 2>/dev/null || fail "${f#"$IOS_DIR"/} does not use the App Group $GROUP"
  done
  ok "App Group checked: $GROUP"
fi

# 5. iPhone only. As an iPad app, a portrait-only build is rejected at upload
# (iPad multitasking needs all four orientations), so every target must say 1.
if [ -f "$PBXPROJ" ]; then
  other="$(grep -E 'TARGETED_DEVICE_FAMILY = ' "$PBXPROJ" | grep -vE 'TARGETED_DEVICE_FAMILY = 1;' | sort -u | tr -d '\t' || true)"
  [ -z "$other" ] && ok "iPhone only (TARGETED_DEVICE_FAMILY 1)" \
    || fail "a target is built for iPhone and iPad or another device ($other): set TARGETED_DEVICE_FAMILY \"1\" on every target in project.yml and run xcodegen generate"
fi

# 6. No signing team ID in committed files; the local one is gitignored.
# YOURTEAMID is the placeholder in Local.xcconfig.example.
leak=""
for f in "$SPEC" "$PBXPROJ" "$IOS_DIR/Signing.xcconfig" "$IOS_DIR/Local.xcconfig.example" \
  "$IOS_DIR"/BestCardPicker.xcodeproj/xcshareddata/xcschemes/*.xcscheme; do
  [ -f "$f" ] || continue
  grep -E 'DEVELOPMENT_TEAM[[:space:]]*[:=][[:space:]]*"?[A-Z0-9]{10}\b' "$f" | grep -vq 'YOURTEAMID' && leak="$leak$f
"
done
[ -z "$leak" ] && ok "no team ID in committed project files" \
  || fail "a team ID is written into: $(echo "$leak" | sed "s|$IOS_DIR/||g" | tr '\n' ' ')(the repo is public; put it in Local.xcconfig)"
if git -C "$IOS_DIR" rev-parse --is-inside-work-tree >/dev/null 2>&1; then
  git -C "$IOS_DIR" check-ignore -q Local.xcconfig && ok "Local.xcconfig is gitignored" \
    || fail "Local.xcconfig is not gitignored: the team ID would reach the public repo"
  [ -z "$(git -C "$IOS_DIR" status --porcelain -- . 2>/dev/null)" ] && ok "ios/ has no uncommitted changes" \
    || warn "ios/ has uncommitted changes: archive from a committed state so the build matches the repo"
else
  warn "not a git checkout: skipped the gitignore and uncommitted-changes checks"
fi
if [ -f "$IOS_DIR/Local.xcconfig" ] && grep -Eq '^[[:space:]]*DEVELOPMENT_TEAM[[:space:]]*=[[:space:]]*[A-Z0-9]{10}[[:space:]]*$' "$IOS_DIR/Local.xcconfig" && ! grep -q 'YOURTEAMID' "$IOS_DIR/Local.xcconfig"; then
  ok "Local.xcconfig sets a 10-character team ID (check it is your paid team, under your own name)"
else
  warn "Local.xcconfig is missing or has no 10-character DEVELOPMENT_TEAM: needed to archive (TESTFLIGHT.md step 1)"
fi

echo
echo "preflight: $fails failed, $warns warning(s)"
[ "$fails" -eq 0 ]
