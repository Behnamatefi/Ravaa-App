#!/bin/bash
# Keep all mutable data private to the test, including model backups and preferences.
set -euo pipefail
ROOT="$(cd "$(dirname "$0")/../.." && pwd)"
cd "$ROOT"
mkdir -p build/phase4.1
FIXTURES="${RAVAA_FIXTURES:-$ROOT/../web/tests/fixtures}"
if [ -d "$ROOT/build/community/pack" ]; then
  export RAVAA_TEST_COMMUNITY="$ROOT/build/community/pack"
fi
export RAVAA_TEST_FA_WAV="$FIXTURES/audio/fa-scientists.wav"
export RAVAA_TEST_LONG_WAV="$FIXTURES/generated/long-fa.wav"
test -s "$RAVAA_TEST_FA_WAV"
test -s "$RAVAA_TEST_LONG_WAV"
RAVAA_SUPPORT_DIR="$(mktemp -d "$ROOT/build/phase4.1/selftest.XXXXXX")"
export RAVAA_SUPPORT_DIR
trap 'rm -rf -- "$RAVAA_SUPPORT_DIR"' EXIT
export HOME="$RAVAA_SUPPORT_DIR" CFFIXED_USER_HOME="$RAVAA_SUPPORT_DIR" TMPDIR="$RAVAA_SUPPORT_DIR"
export PATH=/usr/bin:/bin:/usr/sbin:/sbin
sandbox-exec -f scripts/phase4/offline.sb native/.build/release/ravaa-bench store selftest > build/phase4.1/selftest.json
python3 - <<'PY'
import json
d=json.load(open("build/phase4.1/selftest.json"))
assert d['ok'] and d['failed']==0 and d['checks']>=210
print(d['checks'],'passed')
PY
