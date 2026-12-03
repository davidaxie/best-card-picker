#!/bin/sh
# Run the Swift engine package tests (BestCardEngine + CardPickerCore).
# Works with full Xcode, and on a Mac with only the Command Line Tools: those
# ship swift-testing in a framework folder SwiftPM doesn't search by default,
# so plain `swift test` fails there with "no such module 'Testing'".
# Extra arguments go to `swift test` (for example --filter Parity).
set -eu
cd "$(dirname "$0")/../Packages/BestCardEngine"
DEV="$(xcode-select -p 2>/dev/null || true)"
case "$DEV" in
  */CommandLineTools)
    F="$DEV/Library/Developer/Frameworks"
    L="$DEV/Library/Developer/usr/lib"
    exec swift test \
      -Xswiftc -F -Xswiftc "$F" \
      -Xlinker -F -Xlinker "$F" \
      -Xlinker -rpath -Xlinker "$F" \
      -Xlinker -rpath -Xlinker "$L" \
      "$@"
    ;;
  *)
    exec swift test "$@"
    ;;
esac
