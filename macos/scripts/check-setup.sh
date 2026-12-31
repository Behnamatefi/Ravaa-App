#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")/.."
APP="$(cd "$1" && pwd)/Contents/MacOS/RavaaApp"
BASE="$(mktemp -d "$PWD/build/gui-setup-XXXXXX")"
echo "$BASE"
export RAVAA_SUPPORT_DIR="$BASE" RAVAA_TEST_MEDIA="$PWD/../web/tests/fixtures/audio/en-islands.wav"
export CFFIXED_USER_HOME="$BASE/Home" HOME="$BASE/Home" TMPDIR="$BASE/tmp"
mkdir -p "$HOME" "$TMPDIR" "$BASE/evidence"
test -s "$RAVAA_TEST_MEDIA"
for mode in first retry finish reopen update; do
    runner=(/usr/bin/env)
    case "$mode" in
        first|finish|reopen) runner=(sandbox-exec -f "$PWD/scripts/phase4/offline.sb");;
    esac
    "${runner[@]}" "$APP" --snapshot "$BASE/evidence" --snapshot-mode "setup-$mode" -ApplePersistenceIgnoreState YES
done
