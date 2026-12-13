#!/bin/sh
# Runs the whole iOS test suite (package, app unit and UI tests) under a
# sanitizer and fails on any report:
#   address  Address Sanitizer, with the Undefined Behavior Sanitizer
#   thread   Thread Sanitizer
# Main Thread Checker is on in every run (Xcode's default for tests); its
# reports, like every runtime issue, show up as warnings on the test.
#
#   ios/scripts/sanitizers.sh address "BCP polish iPhone 17"
#   ios/scripts/sanitizers.sh thread "BCP audit iPhone 17"
#
# The two can run at the same time on two simulators. Results go to
# ios/build/sanitizers/<kind>/: xcodebuild.log, result.xcresult and app-logs/,
# where the UI-tested app writes its sanitizer output (UITests.swift,
# XCUIApplication.cardPicker). Exit 1 on a failed test, a sanitizer report or
# a runtime warning.
set -eu
KIND=${1:-}
DEVICE=${2:-iPhone 17}
case $KIND in
  address) FLAGS="-enableAddressSanitizer YES -enableUndefinedBehaviorSanitizer YES" ;;
  thread) FLAGS="-enableThreadSanitizer YES" ;;
  *) echo "usage: $0 address|thread [simulator name]" >&2; exit 2 ;;
esac
cd "$(dirname "$0")/.."
# By id: a name alone matches only the newest iOS's simulators.
UDID=$(xcrun simctl list devices available | grep -F "    $DEVICE (" | head -1 | grep -oE '[0-9A-F-]{36}' || true)
[ -n "$UDID" ] || { echo "no simulator named $DEVICE" >&2; exit 2; }
OUT=$PWD/build/sanitizers/$KIND
rm -rf "$OUT"   # only this kind's own folder
mkdir -p "$OUT/app-logs"
LOG=$OUT/xcodebuild.log

# The suite expects the default look; audit.sh's last look is the largest text.
xcrun simctl boot "$UDID" 2>/dev/null || true
xcrun simctl bootstatus "$UDID" -b >/dev/null
xcrun simctl ui "$UDID" appearance light
xcrun simctl ui "$UDID" content_size large

status=0
# xcodebuild hands TEST_RUNNER_ variables to the test runner, prefix removed.
# shellcheck disable=SC2086
TEST_RUNNER_SANITIZER_LOG_DIR="$OUT/app-logs" xcodebuild test \
  -project BestCardPicker.xcodeproj -scheme BestCardPicker \
  -destination "id=$UDID" \
  -derivedDataPath "build/dd-$KIND" -resultBundlePath "$OUT/result.xcresult" \
  $FLAGS COMPILATION_CACHE_ENABLE_CACHING=NO > "$LOG" 2>&1 || status=1

REPORTS='ERROR: AddressSanitizer|WARNING: ThreadSanitizer|runtime error:|Main Thread Checker'
passed=$(grep -cE "Test Case .* passed" "$LOG" || true)
failed=$(grep -cE "Test Case .* failed" "$LOG" || true)
in_tests=$(grep -cE "$REPORTS" "$LOG" || true)
in_app=$(cat "$OUT"/app-logs/* 2>/dev/null | grep -cE "$REPORTS" || true)
warnings=$(grep -cE "^<unknown>:0: warning: " "$LOG" || true)
launches=$(find "$OUT/app-logs" -type f | wc -l | tr -d ' ')

echo "sanitizers ($KIND): $passed passed, $failed failed; reports: $in_tests in tests, $in_app in the app ($launches app logs); $warnings runtime warning(s)"
grep -E "Test Case .* failed|^<unknown>:0: warning: |$REPORTS" "$LOG" | cut -c1-300 | sort | uniq -c | head -20 || true
grep -lE "$REPORTS" "$OUT"/app-logs/* 2>/dev/null | head -5 || true
# No app logs would mean the app's own reports went nowhere.
[ "$launches" -gt 0 ] || echo "no app logs: the UI-tested app's sanitizer output wasn't captured" >&2
[ "$status" -eq 0 ] && [ "$failed" -eq 0 ] && [ "$in_tests" -eq 0 ] && [ "$in_app" -eq 0 ] && [ "$warnings" -eq 0 ] && [ "$launches" -gt 0 ]
