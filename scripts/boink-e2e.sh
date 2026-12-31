#!/usr/bin/env bash
# Browser tests of the template apps, on the check host, so a broken promise of
# an inferred write mode fails a test (docs/TEMPLATES_DESIGN.md 3.1):
#   examples/todomvc_l3/specs/ (the TodoMVC behavior specs, on the web spec runner:
#   scripts/spec-web.sh --serve-dir) and examples/todomvc_l3/tests/key_calls_test.roc (its counts)
#   against the TodoMVC template examples/todomvc,
#   tests/e2e/jsbench_l3_test.roc against the jsbench template examples/jsbench,
#   tests/e2e/stress_l3_test.roc against the stress template examples/stress,
#   tests/e2e/outer_test.roc against examples/outer (a list whose items read an outer field),
#   tests/e2e/parts_test.roc against examples/parts (components and a plain view at their place),
#   tests/e2e/writers_test.roc against examples/writers (the writers of `ctx.at`, X2),
#   tests/e2e/calc_test.roc against examples/calc (the hole calls of each key, V3c),
#   tests/e2e/search_test.roc against examples/search (`{#await}`: a new key cancels, catch, retry; AW3),
#   tests/e2e/rows_test.roc against examples/rows (`{#await}` in each item, its task reads the item; AW6.2),
#   tests/e2e/plain_await_test.roc against examples/plain_await (an `Html.await` in a plain view settles; AW11),
#   tests/e2e/comps_test.roc against examples/comps (`{#await}` in a component used twice; AW6.3),
#   tests/e2e/index_test.roc against examples/index (index holes after rows shift, a task keyed on the index; IX1),
#   tests/e2e/ce_test.roc against examples/ce (custom element events; CE1),
#   tests/e2e/match_test.roc against examples/match (`{#match}`: payload writes and labels; JF5),
#   tests/e2e/slots_test.roc against examples/slots (component children; JF7),
#   tests/e2e/slots_nested_test.roc against examples/slots_nested (content in components),
#   tests/e2e/slots_args_test.roc against examples/slots_args (slot arguments, slots in eaches),
#   tests/e2e/loads_retry_test.roc against examples/loads_retry (loads on the real clock; LOAD_DESIGN 3.4),
#   tests/e2e/loads_boot_test.roc against examples/loads_boot (a load of a root layout at the first paint),
#   tests/e2e/lib_test.roc against examples/lib (imports by path from lib/).
# A template app is built the ops way (scripts/roc-build-app.sh, W7): the check host gets
# the template's op list with its read and write sets (docs/TEMPLATES_DESIGN.md 5.11), and the
# debug check verifies each skipped hole. The view flavor (`Template.lower(view)`) is gone.
# Usage: boink-e2e.sh <roc> <opt> <port> [ops] (`ops` is accepted and changes nothing). The
# apps are built as build/boink-<opt>/{todomvc,jsbench,stress,outer,parts,writers,calc,search,rows,plain_await,comps,index,ce,match,slots,slots_nested,slots_args,docs_md,loads_retry,loads_boot,lib}.wasm and
# served under /todomvc/, ... The tests and specs of the L3 twins (todomvc_l3, jsbench_l3, stress_l3)
# run on the three templates: BOINK_PAGE_AS (below) makes them open the template's page.
# Parts (CI2): the whole suite takes more than the 600 s cap of one job, so the env
# BOINK_E2E_PART selects a part (zig build e2e-templates-1 to -4). Each part builds only its
# own apps:
#   1: examples/todomvc, the specs of examples/todomvc_l3/specs/ and key_calls_test;
#   2 to 4: the other 19 apps and their 19 tests under tests/e2e/, in the table APPS below
#      (one part of 16 took 436 to 498 s under load, near the cap; split by
#      measured time: the builds of parts and plain_await take about 90 s each, CI2b).
# No BOINK_E2E_PART (or an empty one) runs all parts, as one job.
set -u
part=${BOINK_E2E_PART:-}
case $part in
  ''|1|2|3|4) ;;
  *) echo "BOINK_E2E_PART must be 1 to 4 or empty, not '$part'" >&2; exit 2 ;;
esac
# APPS: part, the app's wasm name (its name as `zig build web-apps` gives it, so e2e-web runs
# the tests too; jsbench and stress are the templates examples/jsbench and examples/stress), its
# directory under examples/, its test.
APPS="2 jsbench jsbench tests/e2e/jsbench_l3_test.roc
2 stress stress tests/e2e/stress_l3_test.roc
2 outer outer tests/e2e/outer_test.roc
2 parts parts tests/e2e/parts_test.roc
2 writers writers tests/e2e/writers_test.roc
3 calc calc tests/e2e/calc_test.roc
3 search search tests/e2e/search_test.roc
3 rows rows tests/e2e/rows_test.roc
3 plain_await plain_await tests/e2e/plain_await_test.roc
3 docs_md docs_md tests/e2e/docs_md_test.roc
4 comps comps tests/e2e/comps_test.roc
4 index index tests/e2e/index_test.roc
4 ce ce tests/e2e/ce_test.roc
4 match match tests/e2e/match_test.roc
4 slots slots tests/e2e/slots_test.roc
4 slots_nested slots_nested tests/e2e/slots_nested_test.roc
4 slots_args slots_args tests/e2e/slots_args_test.roc
4 loads_retry loads_retry tests/e2e/loads_retry_test.roc
4 loads_boot loads_boot tests/e2e/loads_boot_test.roc
4 lib lib tests/e2e/lib_test.roc"
# The rows of APPS that this run takes (all with no part, none for part 1).
mine=$(printf '%s\n' "$APPS" | awk -v p="$part" 'p == "" || $1 == p')
root=$(cd "$(dirname "$0")/.." && pwd)
roc=$(cd "$(dirname "$1")" && pwd)/$(basename "$1")
opt=$2 port=$3
dir=boink-$opt
cd "$root"
scripts/free-port.sh --check "$port" 1 || exit 1
export TMPDIR=$root/.tmp/tmp
mkdir -p "$TMPDIR"
pw="$root/tools/playwright/node_modules/.bin"
if [ ! -x "$pw/playwright" ]; then
  echo "Playwright not found in tools/. Run scripts/fetch-tools.sh (needs npm)." >&2
  exit 1
fi
out=build/$dir
if [ -z "$part" ] || [ "$part" = 1 ]; then
  scripts/roc-build-app.sh "$roc" "$opt" examples/todomvc/app.roc "$out/todomvc.wasm" || exit 1
fi
while read -r _ name src _; do
  [ -n "$name" ] || continue
  t0=$SECONDS
  scripts/roc-build-app.sh "$roc" "$opt" "examples/$src/app.roc" "$out/$name.wasm" || exit 1
  echo "built $name.wasm ($((SECONDS - t0)) s)"
done <<< "$mine"

# The L3 twins' tests and specs name their own app; here they open the template's page.
export BOINK_PAGE_AS="todomvc_l3=todomvc jsbench_l3=jsbench stress_l3=stress"
export PATH="$(dirname "$roc"):$pw:$PATH"
export PLAYWRIGHT_BROWSERS_PATH="$root/tools/ms-playwright" JOY_E2E_URL="http://127.0.0.1:$port" JOY_OPT="$dir"
# The counts that differ from the L3 apps' (the tests' defaults). outer_test and parts_test
# run only on templates, so their defaults are their counts here.
# An add calls 12 holes, as on the L3 app (the test's default): the new-todo keydown is
# statements that write `todos`, `draft` and `next_id`, not `model` (docs/BOINK_RUN_WRITES.md 16).
# Before, `model = add_key(e, model)` wrote the root, and an add called 15.
# "Update every 10th row" is a `map_with_index` statement (PF4, docs/TEMPLATES_DESIGN.md 4.5): the
# engine refreshes the label hole of the 100 changed rows (100 calls) and no keys call runs.
# (A write of the whole list calls 3 holes of each of the 1,000 rows and the keys hole: 3,002 calls, 1,000 keys.)
export JSBENCH_UPDATE_KEYS=0 JSBENCH_UPDATE_CALLS=100
# A select calls the selected key hole and the class hole of the old and the new row, not
# their id and label holes (docs/TEMPLATES_DESIGN.md 5.11).
export JSBENCH_SELECT_CALLS=3
# The remove link is a drop self (W4): only its one-key read runs; the selected key hole
# reads `selected`, which the drop does not write.
export JSBENCH_REMOVE_CALLS=1
# Append and swap are edit statements (docs/TEMPLATES_DESIGN.md 4.5, W5): the host applies their
# reports. The swap moves two rows with no call (the selected key hole reads `selected`,
# which the swap does not write); the append reads the keys of the 1,000 new rows only
# (one range call) and calls their 3,000 holes.
export JSBENCH_SWAP_CALLS=0 JSBENCH_APPEND_KEYS=1000 JSBENCH_APPEND_CALLS=3001
# Typing in a todo's edit field writes `todos.draft`. With the read sets at their depth
# (docs/BOINK_WRITES.md W3) it misses the toggle-all hole and the "clear completed"
# `{#if}`, which read `todos.done`. An item hole reads its bound paths alone (AW13), so it
# also misses the row's class, checkbox, title and `{#if}` holes (`todos.done`,
# `todos.editing`, `todos.title`), and `left(model)` reads `todos.done` (DS1), so it misses
# the two `left` holes: 4 holes, not 6 (before DS1), 10 (before AW13), 12 (W1's root fields)
# or 16 (no sets).
export TODOMVC_EDIT_CALLS=4
# The keydowns of the template are statements (docs/BOINK_RUN_WRITES.md 16): each act reports
# the arms that ran. A key that runs no arm calls no hole (`a`, `x`); Escape writes only
# `todos.editing` and `todos.draft`, so the row's checkbox and title holes (`todos.done`,
# `todos.title`, AW13) and the two `left` holes (`todos.done`, DS1) are not called: 5, was 7
# before DS1 and 9 before AW13. A commit writes the fields that `commit` changes
# (`todos.editing`, `todos.title`), so the holes that read only `todos.done` or
# `todos.draft` are not called: 6, was 11 when it wrote `todos`.
# examples/todomvc_l3/tests/key_calls_test.roc.
export TODOMVC_KEY_CALLS="a 0, Enter 12, x 0, Escape 5, commit 6, drop 7"
pass=0 fail=0
# The TodoMVC behavior specs on the template's build, with the goldens of the L3 app's
# (docs/BOINK_SPECS.md 6.11): spec-web serves build/boink-<opt> on its own server, from the
# first free port from <port>, and stops it before the server below starts.
if [ -z "$part" ] || [ "$part" = 1 ]; then
  if scripts/spec-web.sh "$roc" "$opt" "$port" --serve-dir "$out" examples/todomvc_l3/specs/*.scm; then
    pass=$((pass + 1)); echo "PASS examples/todomvc_l3/specs (spec-web --serve-dir $out)"
  else
    fail=$((fail + 1)); echo "FAIL examples/todomvc_l3/specs (spec-web --serve-dir $out)"
  fi
fi
node platforms/web/www/serve.mjs "$port" "$dir" >/dev/null 2>&1 9>&- &
server=$!
trap 'kill $server 2>/dev/null || true' EXIT
for _ in $(seq 100); do
  curl -sf -o /dev/null "$JOY_E2E_URL/todomvc/" && break
  kill -0 $server 2>/dev/null || { echo "dev server exited (port $port in use?)" >&2; exit 1; }
  sleep 0.1
done
tests=$(printf '%s\n' "$mine" | awk '{ print $4 }')
if [ -z "$part" ] || [ "$part" = 1 ]; then tests="examples/todomvc_l3/tests/key_calls_test.roc $tests"; fi
for t in $tests; do
  t0=$SECONDS
  if res=$(timeout 300 "$roc" --opt=speed "$t" 2>&1); then
    pass=$((pass + 1)); echo "PASS $t ($((SECONDS - t0)) s)"
    # ALLOC_RECORD set (Browser.allocs!): the measured lines, for tests/e2e/alloc_limits.txt.
    if [ -n "${ALLOC_RECORD:-}" ]; then printf '%s\n' "$res" | grep '^alloc-limit ' || true; fi
  else
    fail=$((fail + 1)); echo "FAIL $t ($((SECONDS - t0)) s)"; printf '%s\n' "$res" | tail -8
  fi
done
echo "boink e2e${part:+ part $part}: passed $pass, failed $fail"
[ $fail -eq 0 ]
