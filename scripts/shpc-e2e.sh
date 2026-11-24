#!/usr/bin/env bash
# Browser tests of the template apps, on the check host, so a broken promise of
# an inferred write mode fails a test (docs/SHPC_DESIGN.md 3.1):
#   examples/todomvc/tests/ against the TodoMVC template examples/todomvc_shp,
#   tests/e2e/jsbench_test.roc against the jsbench template examples/jsbench_shp,
#   tests/e2e/stress_test.roc against the stress template examples/stress_shp,
#   tests/e2e/outer_test.roc against examples/outer_shp (a list with a fingerprint),
#   tests/e2e/parts_test.roc against examples/parts_shp (components and a plain view at their place).
# Without `ops` the app is the template's view flavor (`Template.lower(view)`): no labels,
# so every set is all, though every host reads the sets (docs/SHPADOINKLE_WRITES.md W6).
# Usage: shpc-e2e.sh <roc> <opt> <port> [ops]. The apps are built as
# build/shpc-<opt>/{todomvc,jsbench,stress,outer_shp}.wasm and served under /todomvc/, ...
# `ops`: on the ops flavor of the check host (scripts/roc-build-app.sh), into
# build/shpc-check-ops-<opt>/: the host gets the template's op list with its read and write
# sets (docs/SHPC_DESIGN.md 5.11), and the debug check verifies each skipped hole.
set -u
root=$(cd "$(dirname "$0")/.." && pwd)
roc=$(cd "$(dirname "$1")" && pwd)/$(basename "$1")
opt=$2 port=$3 flavor=${4:-}
dir=shpc-$opt
[ "$flavor" = ops ] && dir=shpc-check-ops-$opt
cd "$root"
export TMPDIR=$root/.tmp/tmp
mkdir -p "$TMPDIR"
pw="$root/tools/playwright/node_modules/.bin"
if [ ! -x "$pw/playwright" ]; then
  echo "Playwright not found in tools/. Run scripts/fetch-tools.sh (needs npm)." >&2
  exit 1
fi
out=build/$dir
for app in todomvc jsbench stress; do
  scripts/roc-build-app.sh "$roc" "$opt" "examples/${app}_shp/app.roc" "$out/$app.wasm" $flavor || exit 1
done
# Its own name, as `zig build apps` gives it, so e2e-shp runs the test too (the view flavor).
scripts/roc-build-app.sh "$roc" "$opt" examples/outer_shp/app.roc "$out/outer_shp.wasm" $flavor || exit 1
scripts/roc-build-app.sh "$roc" "$opt" examples/parts_shp/app.roc "$out/parts_shp.wasm" $flavor || exit 1
export PATH="$(dirname "$roc"):$pw:$PATH"
export PLAYWRIGHT_BROWSERS_PATH="$root/tools/ms-playwright" JOY_E2E_URL="http://127.0.0.1:$port" JOY_OPT="$dir"
# The template calls 15 holes for an add, not 16: its list is a derived index list,
# `todos.keep_if(|t| visible(filter, t))` (docs/SHPC_DESIGN.md 5.12), so the each has
# no watched hole for the filter.
export TODOMVC_ADD_CALLS=15
# "Update every 10th row" is no statement form of the template (docs/SHPC_DESIGN.md 4.5):
# the list refreshes in full, with or without the sets.
export JSBENCH_UPDATE_KEYS=1000 JSBENCH_UPDATE_CALLS=3002
# The view flavor has no labels, so its swap and append statements report to no list: a
# shape write, the keys hole and the selected key hole (2 calls), and all 2,000 keys.
[ "$flavor" = ops ] || export JSBENCH_SWAP_CALLS=2 JSBENCH_APPEND_KEYS=2000
# With the read sets (ops): a select calls the selected key hole and the class hole
# of the old and the new row, not their id and label holes (docs/SHPC_DESIGN.md 5.11).
[ "$flavor" = ops ] && export JSBENCH_SELECT_CALLS=3
# The remove link is a drop self (W4): with sets only its one-key read runs; the selected
# key hole reads `selected`, which the drop does not write.
[ "$flavor" = ops ] && export JSBENCH_REMOVE_CALLS=1
# Append and swap are edit statements (docs/SHPC_DESIGN.md 4.5, W5): with sets the host
# applies their reports. The swap moves two rows with no call (the selected key hole reads
# `selected`, which the swap does not write); the append reads the keys of the 1,000 new
# rows only (one range call) and calls their 3,000 holes.
[ "$flavor" = ops ] && export JSBENCH_SWAP_CALLS=0 JSBENCH_APPEND_KEYS=1000 JSBENCH_APPEND_CALLS=3001
# With the read sets: a write of `note` skips the fingerprint of the rows (8.1, E7).
[ "$flavor" = ops ] && export OUTER_NOTE_CALLS=2
# A write of `marks`, which the rows read: the list's set names it, so the rows refresh
# with no fingerprint call (W4): 100 mark holes, 101 with the fingerprint.
[ "$flavor" = ops ] && export OUTER_MARK_CALLS=100
# Typing in a todo's edit field writes `todos.draft`. With the read sets at their depth
# (docs/SHPADOINKLE_WRITES.md W3) it misses the toggle-all hole and the "clear completed"
# `{#if}`, which read `todos.done`: 10 holes, not 12 (W1's root fields) or 16 (no sets).
if [ "$flavor" = ops ]; then export TODOMVC_EDIT_CALLS=10; else export TODOMVC_EDIT_CALLS=16; fi
# The components and the plain view sit in label scopes of their place (W3): a write of
# `other` calls only the button's hole with the sets.
[ "$flavor" = ops ] && export PARTS_OTHER_CALLS=1
node platforms/shpadoinkle/www/serve.mjs "$port" "$dir" >/dev/null 2>&1 &
server=$!
trap 'kill $server 2>/dev/null || true' EXIT
for _ in $(seq 100); do
  curl -sf -o /dev/null "$JOY_E2E_URL/todomvc/" && break
  kill -0 $server 2>/dev/null || { echo "dev server exited (port $port in use?)" >&2; exit 1; }
  sleep 0.1
done
pass=0 fail=0
for t in examples/todomvc/tests/*_test.roc tests/e2e/jsbench_test.roc tests/e2e/stress_test.roc tests/e2e/outer_test.roc tests/e2e/parts_test.roc; do
  if res=$(timeout 300 "$roc" --opt=speed "$t" 2>&1); then
    pass=$((pass + 1)); echo "PASS $t"
  else
    fail=$((fail + 1)); echo "FAIL $t"; printf '%s\n' "$res" | tail -8
  fi
done
echo "shpc e2e: passed $pass, failed $fail"
[ $fail -eq 0 ]
