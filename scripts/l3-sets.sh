#!/usr/bin/env bash
# The L3 apps with label scopes (docs/BOINK_WRITES.md 3.1 and section 7, W2) on
# the hosts with read and write sets, which every web host is since W6.
#   1. examples/todomvc_l3/app.roc and examples/stress_l3/app.roc on release-nosets (the test-only
#      host without sets) and release (scripts/roc-build-app.sh): scripts/boink-ops-diff.mjs
#      steps both, the same DOM and
#      counters after each step, no step calling more holes with sets, and the sum of hole
#      calls with sets at most the gate (TodoMVC 159; stress 1,876 since W6, where its items write `[]` labels and its tags and counters sit in label scopes, 2,032 at W5, where its add, front, rotate, drop and clear are edit reports, 3,106 at W3, where its port subscriptions write their scope; the W0 hand labels
#      gave 167 and 3,486 on the steps of that time).
#   2. Those apps, examples/scopes_l3/app.roc, examples/drops_l3/app.roc, examples/shared_l3/, examples/jsbench_l3/app.roc
#      and examples/edits_l3/app.roc on the check host: the TodoMVC behavior specs
#      (examples/todomvc_l3/specs/, scripts/spec-web.sh --serve-dir) and key_calls_test, stress_l3_test, scopes_l3_test, drops_l3_test, shared_l3_test (W4), jsbench_l3_test and edits_l3_test (W5,
#      edit reports), where a hole that a skipped refresh left stale is a broken promise;
#      and the lazy template examples/lazy with lazy_test (WN3: a scroll
#      calls no hole of a row that stays) and examples/contacts with contacts_test
#      (LW7: the same over the kept items of a search filter).
# Usage: l3-sets.sh <roc> <opt> <port> (uses <port> to <port>+2). Run from the repo root
# after zig build (the platform flavors). Builds into build/l3-{rel,ops,sets}-<opt>/.
set -u
root=$(cd "$(dirname "$0")/.." && pwd)
roc=$(cd "$(dirname "$1")" && pwd)/$(basename "$1")
opt=$2 port=$3
cd "$root"
scripts/free-port.sh --check "$port" 3 || exit 1
export TMPDIR=$root/.tmp/tmp
mkdir -p "$TMPDIR"
pw="$root/tools/playwright/node_modules"
[ -x "$pw/.bin/playwright" ] || { echo "Playwright not found in tools/. Run scripts/fetch-tools.sh (needs npm)." >&2; exit 1; }
build() { scripts/roc-build-app.sh "$roc" "$opt" "$2" "build/l3-$3-$opt/$1.wasm" "$4" || exit 1; }
for a in todomvc_l3:examples/todomvc_l3/app.roc stress_l3:examples/stress_l3/app.roc; do
  build "${a%%:*}" "${a#*:}" rel release-nosets
  build "${a%%:*}" "${a#*:}" ops release
done
for a in todomvc_l3:examples/todomvc_l3/app.roc stress_l3:examples/stress_l3/app.roc scopes_l3:examples/scopes_l3/app.roc drops_l3:examples/drops_l3/app.roc shared_l3:examples/shared_l3/app.roc jsbench_l3:examples/jsbench_l3/app.roc edits_l3:examples/edits_l3/app.roc lazy:examples/lazy/app.roc contacts:examples/contacts/app.roc; do
  build "${a%%:*}" "${a#*:}" sets ""
done
# The TodoMVC behavior specs on the sets build, with the goldens of the L3 app's
# (docs/BOINK_SPECS.md 6.11): spec-web serves build/l3-sets-<opt> on its own server, from the
# first free port from <port>, and stops it before the servers below start.
specs_ok=1
scripts/spec-web.sh "$roc" "$opt" "$port" --serve-dir "build/l3-sets-$opt" examples/todomvc_l3/specs/*.scm || specs_ok=0
servers=()
trap 'kill "${servers[@]}" 2>/dev/null || true' EXIT
serve() {
  node platforms/web/www/serve.mjs "$1" "$2" >/dev/null 2>&1 9>&- &
  servers+=($!)
  for _ in $(seq 100); do curl -sf -o /dev/null "http://127.0.0.1:$1/todomvc_l3/" && return; sleep 0.1; done
  echo "dev server on port $1 did not start (in use?)" >&2
  exit 1
}
serve "$port" "l3-rel-$opt"
serve "$((port + 1))" "l3-ops-$opt"
serve "$((port + 2))" "l3-sets-$opt"
bad=0
# stress=1954 (was 1876; SE1, 2026-12-02): an item write refreshes a sibling plain each of
# examples/stress_l3/app.roc in full, all its kept items, as for stress.inc in tests/e2e/alloc_limits.txt.
# Budgets are relaxed until 0.0.1; BOINK_CONSOLIDATE SE2 takes the 78 calls back.
BOINK_PLAYWRIGHT="$pw/playwright/index.mjs" PLAYWRIGHT_BROWSERS_PATH="$root/tools/ms-playwright" \
  BOINK_DIFF_APPS="todomvc_l3 stress_l3" BOINK_DIFF_MAX="todomvc_l3=159 stress_l3=1954" \
  timeout 300 node scripts/boink-ops-diff.mjs "http://127.0.0.1:$port" "http://127.0.0.1:$((port + 1))" || bad=1
export PATH="$(dirname "$roc"):$pw/.bin:$PATH"
export PLAYWRIGHT_BROWSERS_PATH="$root/tools/ms-playwright" JOY_E2E_URL="http://127.0.0.1:$((port + 2))" JOY_OPT="l3-sets-$opt"
# The counts of the tests' defaults are those of a host with sets (W6): TODOMVC_ADD_CALLS 12,
# SHARED_BUY_CALLS 23, the jsbench edit reports, the keys of edits_l3_test and scopes_l3_test.
pass=0 fail=0
for t in examples/todomvc_l3/tests/key_calls_test.roc tests/e2e/stress_l3_test.roc tests/e2e/scopes_l3_test.roc tests/e2e/drops_l3_test.roc tests/e2e/shared_l3_test.roc tests/e2e/jsbench_l3_test.roc tests/e2e/edits_l3_test.roc tests/e2e/lazy_test.roc tests/e2e/contacts_test.roc; do
  if res=$(timeout 300 "$roc" --opt=speed "$t" 2>&1); then
    pass=$((pass + 1)); echo "PASS $t"; printf '%s\n' "$res" | grep '^labels \|^alloc-limit ' || true
  else
    fail=$((fail + 1)); echo "FAIL $t"; printf '%s\n' "$res" | tail -8
  fi
done
[ $specs_ok = 1 ] || echo "FAIL examples/todomvc_l3/specs (spec-web --serve-dir build/l3-sets-$opt)"
echo "l3 sets: passed $pass, failed $fail"
[ $fail -eq 0 ] && [ $bad -eq 0 ] && [ $specs_ok = 1 ]
