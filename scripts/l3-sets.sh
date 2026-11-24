#!/usr/bin/env bash
# The L3 apps with label scopes (docs/SHPADOINKLE_WRITES.md 3.1 and section 7, W2) on
# the hosts with read and write sets. `zig build e2e-shp` runs them without sets only.
#   1. examples/todomvc/app.roc and examples/stress.roc on release and release-ops
#      (scripts/roc-build-app.sh): scripts/shpc-ops-diff.mjs steps both, the same DOM and
#      counters after each step, no step calling more holes with sets, and the sum of hole
#      calls with sets at most the gate (TodoMVC 159; stress 2,032 since W5, where its add, front, rotate, drop and clear are edit reports, 3,106 at W3, where its port subscriptions write their scope; the W0 hand labels
#      gave 167 and 3,486 on the steps of that time).
#   2. Those apps, examples/scopes.roc, examples/drops.roc, examples/shared/, examples/jsbench.roc
#      and examples/edits.roc on the check host with sets (the ops flavor): the TodoMVC suite,
#      stress_test, scopes_test, drops_test, shared_test (W4), jsbench_test and edits_test (W5,
#      edit reports), where a hole that a skipped refresh left stale is a broken promise.
# Usage: l3-sets.sh <roc> <opt> <port> (uses <port> to <port>+2). Run from the repo root
# after zig build (the platform flavors). Builds into build/l3-{rel,ops,sets}-<opt>/.
set -u
root=$(cd "$(dirname "$0")/.." && pwd)
roc=$(cd "$(dirname "$1")" && pwd)/$(basename "$1")
opt=$2 port=$3
cd "$root"
export TMPDIR=$root/.tmp/tmp
mkdir -p "$TMPDIR"
pw="$root/tools/playwright/node_modules"
[ -x "$pw/.bin/playwright" ] || { echo "Playwright not found in tools/. Run scripts/fetch-tools.sh (needs npm)." >&2; exit 1; }
build() { scripts/roc-build-app.sh "$roc" "$opt" "$2" "build/l3-$3-$opt/$1.wasm" "$4" || exit 1; }
for a in todomvc:examples/todomvc/app.roc stress:examples/stress.roc; do
  build "${a%%:*}" "${a#*:}" rel release
  build "${a%%:*}" "${a#*:}" ops release-ops
done
for a in todomvc:examples/todomvc/app.roc stress:examples/stress.roc scopes:examples/scopes.roc drops:examples/drops.roc shared:examples/shared/app.roc jsbench:examples/jsbench.roc edits:examples/edits.roc; do
  build "${a%%:*}" "${a#*:}" sets ops
done
servers=()
trap 'kill "${servers[@]}" 2>/dev/null || true' EXIT
serve() {
  node platforms/shpadoinkle/www/serve.mjs "$1" "$2" >/dev/null 2>&1 &
  servers+=($!)
  for _ in $(seq 100); do curl -sf -o /dev/null "http://127.0.0.1:$1/todomvc/" && return; sleep 0.1; done
  echo "dev server on port $1 did not start (in use?)" >&2
  exit 1
}
serve "$port" "l3-rel-$opt"
serve "$((port + 1))" "l3-ops-$opt"
serve "$((port + 2))" "l3-sets-$opt"
bad=0
SHP_PLAYWRIGHT="$pw/playwright/index.mjs" PLAYWRIGHT_BROWSERS_PATH="$root/tools/ms-playwright" \
  SHP_DIFF_APPS="todomvc stress" SHP_DIFF_MAX="todomvc=159 stress=2032" \
  timeout 300 node scripts/shpc-ops-diff.mjs "http://127.0.0.1:$port" "http://127.0.0.1:$((port + 1))" || bad=1
export PATH="$(dirname "$roc"):$pw/.bin:$PATH"
export PLAYWRIGHT_BROWSERS_PATH="$root/tools/ms-playwright" JOY_E2E_URL="http://127.0.0.1:$((port + 2))" JOY_OPT="l3-sets-$opt"
# With the labels an add calls 12 holes, not 16: the draft, the todo count and the
# filter links are in scopes that the add writes or misses.
export TODOMVC_ADD_CALLS=12
# "buy" writes the shared state of the products' pair scope: every row refreshes, and the
# list makes no fingerprint call (W4; 21 with the fingerprint).
export SHARED_BUY_CALLS=20
# Edit reports (W5): jsbench's update reads no key and calls the 3 holes of the 100 rows
# named and the selected key hole; its swap moves two rows with no keys call (1 call: the
# selected key hole); its append reads the keys of the 1,000 new rows only.
export JSBENCH_UPDATE_KEYS=0 JSBENCH_UPDATE_CALLS=301 JSBENCH_SWAP_CALLS=1 JSBENCH_APPEND_KEYS=1000
# edits_test checks the keys each edit reads.
export EDITS_SETS=1
# scopes_test checks that an item label (W6) reads no key.
export SCOPES_SETS=1
pass=0 fail=0
for t in examples/todomvc/tests/*_test.roc tests/e2e/stress_test.roc tests/e2e/scopes_test.roc tests/e2e/drops_test.roc tests/e2e/shared_test.roc tests/e2e/jsbench_test.roc tests/e2e/edits_test.roc; do
  if res=$(timeout 300 "$roc" --opt=speed "$t" 2>&1); then
    pass=$((pass + 1)); echo "PASS $t"; printf '%s\n' "$res" | grep '^labels \|^alloc-limit ' || true
  else
    fail=$((fail + 1)); echo "FAIL $t"; printf '%s\n' "$res" | tail -8
  fi
done
echo "l3 sets: passed $pass, failed $fail"
[ $fail -eq 0 ] && [ $bad -eq 0 ]
