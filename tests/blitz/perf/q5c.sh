#!/usr/bin/env bash
# Desktop work queue Q5c (docs/gpu/blitz-design.md 12, "Q5c"): the cost of a key typed in a
# text field named by a `<label for>`, at 10,000 rows. (1) The app tests/blitz/perf/q5c.roc
# with BOINK_UI_TIMES=1 (a `[time]` line per step); (2) the host's frame benchmark with the
# field labelled (BOINK_PERF_FIELD=labelled), Type rows only.
# Needs the host built (scripts/blitz.sh host); run it alone in a memory-capped scope:
#   systemd-run --user --scope --quiet -p MemoryMax=16G -p MemorySwapMax=0 timeout 900 tests/blitz/perf/q5c.sh
. "$(dirname "$0")/../../../scripts/roc-env.sh"
set -euo pipefail
ROOT=$(cd "$(dirname "$0")/../../.." && pwd)
cd "$ROOT"
mkdir -p .tmp/tmp .tmp/blitz/bin
export TMPDIR=$ROOT/.tmp/tmp
export CARGO_TARGET_DIR=${CARGO_TARGET_DIR:-$ROOT/.tmp/blitz/target}
CARGO=${CARGO:-$(command -v cargo || echo "$HOME/.cargo/bin/cargo")}
ROC=${ROC:-tools/roc/roc}
exe=.tmp/blitz/bin/q5c
"$ROC" build $ROC_LOWER --output="$exe" tests/blitz/perf/q5c.roc > "$exe.log" 2>&1 || { cat "$exe.log"; exit 1; }
BOINK_UI_TIMES=1 timeout 300 "$exe" --boink-ui tests/blitz/perf/q5c.txt 2>&1 > /dev/null | grep '^\[time\]\|FAIL' | sed "s/^/q5c: /"
cd platforms/blitz/host
"$CARGO" test --release -j6 --lib --no-run perf::tests::frame_bench 2> /dev/null || "$CARGO" test --release -j6 --lib --no-run perf::tests::frame_bench
BOINK_PERF_FIELD=labelled BOINK_PERF_SIZES=${BOINK_PERF_SIZES:-1000,10000} timeout 600 "$CARGO" test --release -j6 --lib perf::tests::frame_bench -- --ignored --nocapture --test-threads=1 2>&1 | grep '\[frame\]' | grep ' Type \|mount' | sed 's/^test perf::tests::frame_bench \.\.\. //'
