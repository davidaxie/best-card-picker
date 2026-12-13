#!/bin/sh
# Profiles the main flows (UITests/FlowTests.swift) in a Release build, as
# Xcode's Profile action makes, while the flow test drives the app:
#   time    records them with Instruments' Time Profiler, which includes Hangs
#   leaks   checks the app with the leaks tool just after launch and again
#           once they're done, with the app still open (every flow ran twice
#           by then), and fails on any leak the flows added
#
#   ios/scripts/profile.sh time "BCP polish iPhone 17"
#   ios/scripts/profile.sh leaks "BCP polish iPhone 17"
#
# Everything goes to ios/build/profile/: the flow test's log, and the trace
# with a summary of its hangs (open the .trace in Instruments for the detail),
# or the two leaks reports. Exit 1 if the flow test fails, the recording fails,
# there is a Hang, or the flows leak. Stores on the Map come from Apple Maps, so the
# Mac should be online.
set -eu
KIND=${1:-}
DEVICE=${2:-iPhone 17}
case $KIND in
  time | leaks) ;;
  *) echo "usage: $0 time|leaks [simulator name]" >&2; exit 2 ;;
esac
cd "$(dirname "$0")/.."
OUT=$PWD/build/profile
mkdir -p "$OUT"
UDID=$(xcrun simctl list devices available | grep -F "    $DEVICE (" | head -1 | grep -oE '[0-9A-F-]{36}' || true)
[ -n "$UDID" ] || { echo "no simulator named $DEVICE" >&2; exit 2; }
DD=build/dd-profile
xcodebuild build-for-testing -project BestCardPicker.xcodeproj -scheme BestCardPicker -configuration Release \
  -destination "id=$UDID" -derivedDataPath "$DD" -quiet COMPILATION_CACHE_ENABLE_CACHING=NO \
  ENABLE_TESTABILITY=YES   # the scheme's unit tests build too; still optimized

# The profile attaches to the app the flow test launches, so none may be left
# from an earlier run.
xcrun simctl terminate "$UDID" com.davidxie.bestcardpicker 2>/dev/null || true
LEAKS_ENV=0
[ "$KIND" = leaks ] && LEAKS_ENV=1
# The flow test waits 15 seconds before the flows, for Instruments to attach.
TEST_RUNNER_PROFILE_FLOWS=15 TEST_RUNNER_PROFILE_LEAKS=$LEAKS_ENV xcodebuild test-without-building \
  -project BestCardPicker.xcodeproj -scheme BestCardPicker -configuration Release -destination "id=$UDID" \
  -derivedDataPath "$DD" -only-testing:BestCardPickerUITests/FlowTests/testMainFlows \
  > "$OUT/$KIND-test.log" 2>&1 &
TEST=$!
PID=""
for _ in $(seq 1 180); do
  PID=$(pgrep -n -f "$UDID/.*/BestCardPicker.app/BestCardPicker -uiTesting" || true)
  [ -n "$PID" ] && break
  sleep 1
done
if [ -z "$PID" ]; then
  echo "the flow test never launched the app (see $OUT/$KIND-test.log)" >&2
  kill "$TEST" 2>/dev/null || true
  exit 1
fi
# The flow test says Ready once the app is up and the keyboard has opened once.
while kill -0 "$TEST" 2>/dev/null && ! grep -qE "t = +[0-9.]+s Ready$" "$OUT/$KIND-test.log"; do
  sleep 1
done
if ! grep -qE "t = +[0-9.]+s Ready$" "$OUT/$KIND-test.log"; then
  echo "the flow test stopped before the flows (see $OUT/$KIND-test.log)" >&2
  exit 1
fi
status=0
# Leaked blocks the Objective-C runtime allocates as iOS loads a library
# (accessibility, which UI tests turn on, and others) aren't the app's. The
# report leaves them out, but its total still counts them, so this adds up the
# blocks it lists, retain cycles included. Prints that number; nothing if leaks
# couldn't check.
leak_check() {
  leaks --exclude map_images_nolock "$PID" > "$1" 2>&1 || true
  grep -qE "^Process [0-9]+: [0-9]+ leaks? for" "$1" || return 0
  awk '/ROOT (LEAK|CYCLE):/ { n += $1 } END { print n + 0 }' "$1"
}
# The flow test waits 15 seconds after Ready.
if [ "$KIND" = leaks ]; then
  AT_LAUNCH=$(leak_check "$OUT/leaks-launch.txt")
elif [ "$KIND" = time ]; then
  rm -rf "$OUT/time.trace"
  xcrun xctrace record --template "Time Profiler" --device "$UDID" --attach "$PID" --time-limit 20m \
    --no-prompt --output "$OUT/time.trace" > "$OUT/time-xctrace.log" 2>&1 &
  TRACE=$!
fi
# The flow test keeps the app open 2 minutes after this line.
while kill -0 "$TEST" 2>/dev/null && ! grep -qE "t = +[0-9.]+s Flows done$" "$OUT/$KIND-test.log"; do
  sleep 1
done
grep -qE "t = +[0-9.]+s Flows done$" "$OUT/$KIND-test.log" || status=1
if [ "$KIND" = time ]; then
  kill -INT "$TRACE" 2>/dev/null || true
  # Writing the trace takes a while; stop xctrace if it won't.
  for _ in $(seq 1 600); do
    kill -0 "$TRACE" 2>/dev/null || break
    sleep 1
  done
  kill -KILL "$TRACE" 2>/dev/null && { echo "xctrace didn't stop (see $OUT/time-xctrace.log)" >&2; status=1; }
  wait "$TRACE" 2>/dev/null || true
  # Only one recording can use the CPU counters at a time; a failed start still saves a trace.
  if grep -q "Recording failed" "$OUT/time-xctrace.log"; then
    echo "the recording failed (see $OUT/time-xctrace.log)" >&2
    status=1
  fi
else
  AFTER=$(leak_check "$OUT/leaks.txt")
fi
wait "$TEST" || status=1
grep -q "Test Case .*testMainFlows.* passed" "$OUT/$KIND-test.log" || status=1
if [ "$KIND" = time ]; then
  python3 scripts/profile-summary.py "$OUT/time.trace" > "$OUT/time-summary.txt" || status=1
  cat "$OUT/time-summary.txt"
else
  echo "leaks: ${AT_LAUNCH:-?} at launch, ${AFTER:-?} after the flows (reports in $OUT)"
  if [ -z "${AT_LAUNCH:-}" ] || [ -z "${AFTER:-}" ]; then
    echo "no leaks count in a report" >&2
    status=1
  elif [ "$AFTER" -gt "$AT_LAUNCH" ]; then
    status=1
  fi
fi
exit $status
