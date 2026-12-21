#!/usr/bin/env bash
# The culled and unculled list benchmarks of the performance pass (`bench wheel` on
# examples/biglist_l3/blitz.roc: 100,000 rows culled; 10,000 and 1,000 rows mounted with
# `plain`), each script RUNS times (default 3); prints the `[bench]` lines (median, p90, max
# in ms of the event, resolve and paint of each wheel step). Needs the host built
# (scripts/blitz.sh host); `scripts/blitz.sh perf` builds it and runs this and run.sh.
. "$(dirname "$0")/../../../scripts/roc-env.sh"
set -euo pipefail
ROOT=$(cd "$(dirname "$0")/../../.." && pwd)
cd "$ROOT"
mkdir -p .tmp/tmp .tmp/blitz/bin
export TMPDIR=$ROOT/.tmp/tmp
ROC=${ROC:-tools/roc/roc}
RUNS=${RUNS:-3}
exe=.tmp/blitz/bin/biglist-perf
rm -f "$exe"
"$ROC" build $ROC_LOWER --output="$exe" examples/biglist_l3/blitz.roc > .tmp/blitz/build-biglist-perf.log 2>&1 || { cat .tmp/blitz/build-biglist-perf.log; exit 1; }
for s in biglist-bench biglist-plain-10k biglist-plain-1k; do
	for i in $(seq 1 "$RUNS"); do
		timeout 300 "$exe" --boink-ui "tests/blitz/perf/$s.txt" 2>&1 > /dev/null | grep '^\[bench\]' | sed "s/^/$s: /"
	done
done
