#!/usr/bin/env bash
# Browser tests of the template apps, on the check host, so a broken promise of
# an inferred write mode fails a test (docs/SHPC_DESIGN.md 3.1):
#   examples/todomvc/tests/ against the TodoMVC template examples/todomvc_shp,
#   tests/e2e/jsbench_test.roc against the jsbench template examples/jsbench_shp,
#   tests/e2e/stress_test.roc against the stress template examples/stress_shp.
# Usage: shpc-e2e.sh <roc> <opt> <port>. The apps are built as
# build/shpc-<opt>/{todomvc,jsbench,stress}.wasm and served under /todomvc/, ...
set -u
root=$(cd "$(dirname "$0")/.." && pwd)
roc=$(cd "$(dirname "$1")" && pwd)/$(basename "$1")
opt=$2 port=$3
cd "$root"
export TMPDIR=$root/.tmp/tmp
mkdir -p "$TMPDIR"
pw="$root/tools/playwright/node_modules/.bin"
if [ ! -x "$pw/playwright" ]; then
  echo "Playwright not found in tools/. Run scripts/fetch-tools.sh (needs npm)." >&2
  exit 1
fi
out=build/shpc-$opt
scripts/roc-build-app.sh "$roc" "$opt" examples/todomvc_shp/app.roc "$out/todomvc.wasm" || exit 1
scripts/roc-build-app.sh "$roc" "$opt" examples/jsbench_shp/app.roc "$out/jsbench.wasm" || exit 1
scripts/roc-build-app.sh "$roc" "$opt" examples/stress_shp/app.roc "$out/stress.wasm" || exit 1
export PATH="$(dirname "$roc"):$pw:$PATH"
export PLAYWRIGHT_BROWSERS_PATH="$root/tools/ms-playwright" JOY_E2E_URL="http://127.0.0.1:$port" JOY_OPT="shpc-$opt"
# The template calls 17 holes for an add, not 16: each todo has one more hole,
# the `{#if visible(filter, todo)}` flag (docs/SHPC_DESIGN.md 3.1).
export TODOMVC_ADD_CALLS=17
node platforms/shpadoinkle/www/serve.mjs "$port" "shpc-$opt" >/dev/null 2>&1 &
server=$!
trap 'kill $server 2>/dev/null || true' EXIT
for _ in $(seq 100); do
  curl -sf -o /dev/null "$JOY_E2E_URL/todomvc/" && break
  kill -0 $server 2>/dev/null || { echo "dev server exited (port $port in use?)" >&2; exit 1; }
  sleep 0.1
done
pass=0 fail=0
for t in examples/todomvc/tests/*_test.roc tests/e2e/jsbench_test.roc tests/e2e/stress_test.roc; do
  if res=$(timeout 300 "$roc" --opt=speed "$t" 2>&1); then
    pass=$((pass + 1)); echo "PASS $t"
  else
    fail=$((fail + 1)); echo "FAIL $t"; printf '%s\n' "$res" | tail -8
  fi
done
echo "shpc e2e: passed $pass, failed $fail"
[ $fail -eq 0 ]
