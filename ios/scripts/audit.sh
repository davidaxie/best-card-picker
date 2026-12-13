#!/bin/sh
# UI audit: runs UITests/AuditTests in light, dark and the largest
# accessibility text size on its own simulator while recording the screen.
# Each look gets a folder in build/audit/ with a screenshot per step,
# accessibility.txt (Apple's accessibility audit, one issue per line),
# marks.txt (when each transition starts) and video.mp4.
# Run ios/scripts/audit-frames.py on a look's folder afterwards to cut the
# video into frame strips around each mark.
# Needs the Mac online: the Map steps use Apple Maps.
# LOOKS picks the looks, ONLY some tests ("test02Pick test03Map"), OUT the folder,
# NAME and TYPE the simulator (made if missing), e.g. NAME="BCP small SE"
# TYPE="iPhone SE (3rd generation)" for the smallest screen, DD its build folder.
set -eu
cd "$(dirname "$0")/.."

NAME="${NAME:-BCP audit iPhone 17}"
TYPE="${TYPE:-iPhone 17}"
BUNDLE=com.davidxie.bestcardpicker
LOCATION=45.53437,-122.62074   # Portland's Hollywood District, as in screenshots.sh
OUT="${OUT:-$PWD/build/audit}"
DD="${DD:-$PWD/build/dd-audit}"   # its own per simulator, to run two at once
LOOKS="${LOOKS:-light:large dark:large light:accessibility-extra-extra-extra-large}"
TESTS=""
for T in ${ONLY:-}; do TESTS="$TESTS -only-testing:BestCardPickerUITests/AuditTests/$T"; done
[ -n "$TESTS" ] || TESTS="-only-testing:BestCardPickerUITests/AuditTests"

UDID=$(xcrun simctl list devices available | grep -F "$NAME (" | grep -oE '[0-9A-F-]{36}' | head -1 || true)
[ -n "$UDID" ] || UDID=$(xcrun simctl create "$NAME" "$TYPE")
DESTINATION="platform=iOS Simulator,id=$UDID"
xcrun simctl boot "$UDID" 2>/dev/null || true
xcrun simctl bootstatus "$UDID" -b >/dev/null
# Back to the default look before shutting down: the simulator keeps its
# look, and the other test runs expect the default.
trap 'xcrun simctl ui "$UDID" appearance light; xcrun simctl ui "$UDID" content_size large
  xcrun simctl status_bar "$UDID" clear; xcrun simctl shutdown "$UDID"' EXIT
xcrun simctl status_bar "$UDID" override --time 9:41 --dataNetwork wifi --wifiBars 3 \
  --cellularMode active --cellularBars 4 --batteryState charged --batteryLevel 100
xcrun simctl location "$UDID" set "$LOCATION"

xcodebuild build-for-testing -project BestCardPicker.xcodeproj -scheme BestCardPicker \
  -destination "$DESTINATION" -derivedDataPath "$DD" -quiet
xcrun simctl install "$UDID" "$DD/Build/Products/Debug-iphonesimulator/BestCardPicker.app"

for LOOK in $LOOKS; do
  APPEARANCE=${LOOK%%:*}
  SIZE=${LOOK#*:}
  DIR="$OUT/$APPEARANCE-$SIZE"
  rm -rf "$DIR"   # only this look's own folder, never OUT itself
  mkdir -p "$DIR"
  xcrun simctl ui "$UDID" appearance "$APPEARANCE"
  xcrun simctl ui "$UDID" content_size "$SIZE"
  # AuditTests denies location in its last flow; each look starts allowed.
  xcrun simctl privacy "$UDID" grant location-always "$BUNDLE"
  xcrun simctl io "$UDID" recordVideo --codec h264 --force "$DIR/video.mp4" 2>/dev/null &
  RECORDER=$!
  python3 -c 'import time; print(time.time())' > "$DIR/video-start.txt"
  TEST_RUNNER_AUDIT_DIR="$DIR" xcodebuild test-without-building -project BestCardPicker.xcodeproj \
    -scheme BestCardPicker -destination "$DESTINATION" -derivedDataPath "$DD" \
    $TESTS -quiet || echo "audit: some steps failed in $LOOK" >&2
  kill -INT "$RECORDER"
  wait "$RECORDER" || true
  echo "audit: $(ls "$DIR"/*.png | wc -l | tr -d ' ') screenshots, $(wc -l < "$DIR/accessibility.txt" 2>/dev/null || echo 0) accessibility issues in $DIR"
done
