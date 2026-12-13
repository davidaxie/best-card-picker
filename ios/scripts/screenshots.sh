#!/bin/sh
# App Store screenshots: the six shots planned in ios/APPSTORE.md section 3,
# 6.9-inch (1320 x 2868) in ios/build/screenshots/01-pick.png and so on, or
# 6.3-inch (1206 x 2622) in ios/build/screenshots-6.3/.
#
#   ios/scripts/screenshots.sh          # 6.9-inch
#   ios/scripts/screenshots.sh 6.3      # 6.3-inch
#
# Uses an iPhone 17 Pro Max simulator named "BCP shots 6.9" (or an iPhone 17 Pro
# named "BCP shots 6.3"), created the first time, with a 9:41 status bar, light mode, the default text size and its
# location in Portland's Hollywood District, a public shopping area (the saved
# places in the shots are stores there). It grants Always location,
# runs only ScreenshotTests, which taps Allow on the notifications prompt
# (simctl can't grant that one), checks each PNG's size and shuts the
# simulator down. The Map shots need the network: Apple MapKit finds the pins.
set -eu
cd "$(dirname "$0")/.."

case "${1:-6.9}" in
  6.9) NAME="BCP shots 6.9"; TYPE="iPhone 17 Pro Max"; PIXELS="1320 2868 "; OUT="$PWD/build/screenshots" ;;
  6.3) NAME="BCP shots 6.3"; TYPE="iPhone 17 Pro"; PIXELS="1206 2622 "; OUT="$PWD/build/screenshots-6.3" ;;
  *) echo "usage: $0 [6.9|6.3]" >&2; exit 2 ;;
esac
BUNDLE=com.davidxie.bestcardpicker
LOCATION=45.53437,-122.62074
DD="$PWD/build/dd"

UDID=$(xcrun simctl list devices available | grep -F "$NAME (" | grep -oE '[0-9A-F-]{36}' | head -1 || true)
[ -n "$UDID" ] || UDID=$(xcrun simctl create "$NAME" "$TYPE")
DESTINATION="platform=iOS Simulator,id=$UDID"

xcrun simctl bootstatus "$UDID" -b >/dev/null
trap 'xcrun simctl shutdown "$UDID"' EXIT
xcrun simctl ui "$UDID" appearance light
xcrun simctl ui "$UDID" content_size large
xcrun simctl status_bar "$UDID" override --time 9:41 --dataNetwork wifi --wifiBars 3 \
  --cellularBars 4 --batteryState charged --batteryLevel 100
xcrun simctl location "$UDID" set "$LOCATION"

xcodebuild build-for-testing -project BestCardPicker.xcodeproj -scheme BestCardPicker \
  -destination "$DESTINATION" -derivedDataPath "$DD" -quiet
# Install first so Always can be granted before a test starts: no location prompt in a shot.
xcrun simctl install "$UDID" "$DD/Build/Products/Debug-iphonesimulator/BestCardPicker.app"
xcrun simctl privacy "$UDID" grant location-always "$BUNDLE"

rm -rf "$OUT"
mkdir -p "$OUT"
TEST_RUNNER_SCREENSHOTS_DIR="$OUT" xcodebuild test-without-building -project BestCardPicker.xcodeproj \
  -scheme BestCardPicker -destination "$DESTINATION" -derivedDataPath "$DD" \
  -only-testing:BestCardPickerUITests/ScreenshotTests -quiet

COUNT=0
for PNG in "$OUT"/*.png; do
  [ -e "$PNG" ] || continue
  SIZE=$(sips -g pixelWidth -g pixelHeight "$PNG" | awk '/pixel/ { printf "%s ", $2 }')
  [ "$SIZE" = "$PIXELS" ] || { echo "screenshots: $PNG is $SIZE, not $PIXELS" >&2; exit 1; }
  COUNT=$((COUNT + 1))
done
[ "$COUNT" -eq 6 ] || { echo "screenshots: expected 6 PNGs in $OUT, found $COUNT" >&2; exit 1; }
echo "6 screenshots, ${PIXELS% }, in $OUT"
