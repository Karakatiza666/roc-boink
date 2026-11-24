#!/usr/bin/env bash
# The resolve benchmark of the performance pass (D1, D2: docs/gpu/PERF-PASS.md,
# docs/gpu/blitz-design.md 12 "Perf pass"): `perf::tests::resolve_bench` of the desktop host
# (platforms/desktop/host/src/perf.rs), RUNS times (default 3). Each run builds documents with
# the op applier from the ops the engine emits (no Roc, no window, the bundled font) and
# prints, per shape and size, the median and p90 resolve time (ms) of BOINK_PERF_STEPS updates
# (default 15) of each kind: none, one text, one class, one `style` attribute, one row
# inserted. Sizes in rows: BOINK_PERF_SIZES (default 200,2000,10000: about 1k, 10k and 50k
# nodes for the list); shapes: BOINK_PERF_SHAPES (default List,Doc,Table).
#
# The regression tests next to it (`resolve_visits_follow_the_change`,
# `incremental_matches_fresh`) run with the host's unit tests (scripts/desktop.sh test).
# The culled list (examples/biglist) is measured by the harness line `bench wheel`
# (tests/desktop/perf/biglist-bench.txt, `scripts/desktop.sh perf` runs both).
#
# Run it inside a memory-capped scope, alone (timings):
#   systemd-run --user --scope --quiet -p MemoryMax=16G -p MemorySwapMax=0 timeout 900 tests/desktop/perf/run.sh
set -euo pipefail
ROOT=$(cd "$(dirname "$0")/../../.." && pwd)
mkdir -p "$ROOT/.tmp/tmp"
export TMPDIR=$ROOT/.tmp/tmp
export CARGO_TARGET_DIR=${CARGO_TARGET_DIR:-$ROOT/.tmp/desktop/target}
CARGO=${CARGO:-$(command -v cargo || echo "$HOME/.cargo/bin/cargo")}
RUNS=${RUNS:-3}
cd "$ROOT/platforms/desktop/host"
"$CARGO" test --release -j6 --lib --no-run perf::tests::resolve_bench 2> /dev/null || "$CARGO" test --release -j6 --lib --no-run perf::tests::resolve_bench
for i in $(seq 1 "$RUNS"); do
	echo "perf: run $i of $RUNS"
	timeout 300 "$CARGO" test --release -j6 --lib perf::tests::resolve_bench -- --ignored --nocapture --test-threads=1 2>&1 | grep '^\[perf\]\|resolve_bench \.\.\. \[perf\]' | sed 's/^test perf::tests::resolve_bench \.\.\. //'
done
