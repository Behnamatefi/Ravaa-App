#!/bin/bash
# Compile the real app state and capture pipeline into a local, microphone-free test host.
set -euo pipefail
ROOT="$(cd "$(dirname "$0")/../.." && pwd)"
cd "$ROOT"
OUT="$ROOT/build/phase4.1/qa"
mkdir -p "$OUT"
swift build --package-path native -c release --product ravaa-bench
LIB="$ROOT/native/.build/release"
MAP="$ROOT/native/.build/out/Intermediates.noindex/GeneratedModuleMaps/CTinyASR.modulemap"
sources=()
for f in native/Sources/RavaaApp/*.swift; do
    [ "${f##*/}" = RavaaApp.swift ] || sources+=("$f")
done
sed '/^@main$/d' native/Sources/RavaaApp/RavaaApp.swift > "$OUT/RavaaApp.swift"
swiftc -parse-as-library -j 4 -O -module-name RecordingCheck -D RAVAA_REVIEW \
  -target arm64-apple-macosx14.0 -I "$LIB" -I native/Sources/CTinyASR/include \
  -Xcc "-fmodule-map-file=$MAP" -L native/vendor -ltinyasr -lsqlite3 -lz \
  -module-cache-path "$OUT/type-cache" scripts/phase4.1/RecordingChecks.swift \
  "$OUT/RavaaApp.swift" "${sources[@]}" "$LIB/RavaaKit.o" "$LIB/CTinyASR.o" -o "$OUT/check"
ditto "$LIB/RavaaApp_RavaaKit.bundle" "$OUT/RavaaApp_RavaaKit.bundle"
if [ "${1:-}" = --compile-only ]; then exit 0; fi
python3 scripts/phase4.1/check-recording.py "$@"
