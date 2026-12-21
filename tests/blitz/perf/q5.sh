#!/usr/bin/env bash
# Desktop work queue Q5 (large documents, docs/gpu/blitz-design.md 12, "Q5"): the per-step
# costs of two apps at 10,000 rows through Roc and the engine (`BOINK_UI_TIMES=1`, a `[time]`
# line per step: Roc and the engine, op apply, resolve with Blitz's counters, a paint into
# a recording scene, the AccessKit tree), and the frame benchmark of the host
# (`perf::tests::frame_bench`: lists, long documents and tables of 1,000 and 10,000 rows
# built with the op applier; per case and phase the median of BOINK_PERF_STEPS frames).
# Needs the host built (scripts/blitz.sh host); run it alone in a memory-capped scope:
#   systemd-run --user --scope --quiet -p MemoryMax=16G -p MemorySwapMax=0 timeout 900 tests/blitz/perf/q5.sh
. "$(dirname "$0")/../../../scripts/roc-env.sh"
set -euo pipefail
ROOT=$(cd "$(dirname "$0")/../../.." && pwd)
cd "$ROOT"
mkdir -p .tmp/tmp .tmp/blitz/bin
export TMPDIR=$ROOT/.tmp/tmp
export CARGO_TARGET_DIR=${CARGO_TARGET_DIR:-$ROOT/.tmp/blitz/target}
CARGO=${CARGO:-$(command -v cargo || echo "$HOME/.cargo/bin/cargo")}
ROC=${ROC:-tools/roc/roc}
for app in "tests/blitz/sets/edits.roc q5-edits" "examples/biglist_l3/blitz.roc q5-biglist"; do
	set -- $app
	exe=.tmp/blitz/bin/q5-$(basename "$(dirname "$1")")-$(basename "$1" .roc)
	"$ROC" build $ROC_LOWER --output="$exe" "$1" > "$exe.log" 2>&1 || { cat "$exe.log"; exit 1; }
	BOINK_UI_TIMES=1 timeout 300 "$exe" --boink-ui "tests/blitz/perf/$2.txt" 2>&1 > /dev/null | grep '^\[time\]\|FAIL' | sed "s/^/$2: /"
done
cd platforms/blitz/host
"$CARGO" test --release -j6 --lib --no-run perf::tests::frame_bench 2> /dev/null || "$CARGO" test --release -j6 --lib --no-run perf::tests::frame_bench
timeout 600 "$CARGO" test --release -j6 --lib perf::tests::frame_bench -- --ignored --nocapture --test-threads=1 2>&1 | grep '\[frame\]' | sed 's/^test perf::tests::frame_bench \.\.\. //'
