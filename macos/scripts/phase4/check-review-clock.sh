#!/bin/bash
# Host the actual review controller in a separate AppKit test executable.
# Uses the SwiftPM release products already built for ravaa-bench on this Mac.
set -euo pipefail
ROOT="$(cd "$(dirname "$0")/../.." && pwd)"
cd "$ROOT"
OUT="$ROOT/build/phase4"
mkdir -p "$OUT/type-cache"
TEMP="$(mktemp -d "$OUT/clock.XXXXXX")"
trap 'rm -rf -- "$TEMP"' EXIT
LIB="$ROOT/native/.build/release"
MAP="$ROOT/native/.build/out/Intermediates.noindex/GeneratedModuleMaps/CTinyASR.modulemap"
if [ ! -s "$LIB/RavaaKit.o" ] || [ ! -s "$MAP" ]; then
    echo "This clock probe needs the Swift 6.4 release products described in ../docs/BUILDING.md." >&2
    exit 1
fi

# Swap only the entry point in a disposable copy. The app executable and signed
# bundle under review must remain untouched, even if open at the same time.
sources=()
for f in native/Sources/RavaaApp/*.swift; do
    [ "${f##*/}" = RavaaApp.swift ] || sources+=("$f")
done
sed '/^@main$/d' native/Sources/RavaaApp/RavaaApp.swift > "$TEMP/RavaaApp.swift"
swiftc -parse-as-library -j 4 -module-name ReviewControlCheck -D RAVAA_REVIEW -D RAVAA_COMPARISON \
  -target arm64-apple-macosx14.0 -I "$LIB" -I native/Sources/CTinyASR/include \
  -Xcc "-fmodule-map-file=$MAP" -L native/vendor -ltinyasr -lsqlite3 -lz \
  -module-cache-path "$OUT/type-cache" scripts/phase4/ReviewClockCheck.swift \
  "$TEMP/RavaaApp.swift" "${sources[@]}" "$LIB/RavaaKit.o" "$LIB/CTinyASR.o" -o "$TEMP/check"
ditto "$LIB/RavaaApp_RavaaKit.bundle" "$TEMP/RavaaApp_RavaaKit.bundle"

export PATH=/usr/bin:/bin:/usr/sbin:/sbin
export RAVAA_FIXTURE_DIR="${RAVAA_FIXTURES:-$ROOT/../web/tests/fixtures}"
export RAVAA_SUPPORT_DIR="$TEMP/Library" HOME="$TEMP/Home" CFFIXED_USER_HOME="$TEMP/Home" TMPDIR="$TEMP/Tmp"
mkdir -p "$RAVAA_SUPPORT_DIR" "$HOME" "$TMPDIR"
sandbox-exec -f scripts/phase4/offline.sb "$TEMP/check" -ApplePersistenceIgnoreState YES \
  | tee "$OUT/review-clock.txt"
grep -qx PASS "$OUT/review-clock.txt"
