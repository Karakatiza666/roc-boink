#!/usr/bin/env bash
# W0 (docs/SHPADOINKLE_WRITES.md, section 7): hole calls of the L3 TodoMVC and stress
# with hand-written labels, against the same apps without them.
# Usage, from the repo root after `tools/zig/zig build`:
#   git apply experiments/w0-labels/relabel.patch
#   experiments/w0-labels/run.sh <roc> <port>      (uses <port> to <port>+2)
#   git checkout packages/core/Template.roc
# Builds into build/w0-{rel,ops,chk}-size/: the L3 app on the release host, the
# labelled copy on release-ops (the sets host of M4), and the labelled copy on the
# check host with sets. Then scripts/shpc-ops-diff.mjs steps both release builds
# (same DOM and counters after each step, hole calls summed), and the browser tests
# run on the check build, where a skipped hole that changed is a broken promise.
# The add test counts 13 calls there (16 without labels). Run the commands in a
# memory-capped scope (docs: the machine rules).
set -u
root=$(cd "$(dirname "$0")/../.." && pwd)
roc=$(cd "$(dirname "$1")" && pwd)/$(basename "$1")
port=$2
cd "$root"
export TMPDIR=$root/.tmp/tmp
mkdir -p "$TMPDIR"
for app in todomvc stress; do
  src=examples/stress.roc
  [ $app = todomvc ] && src=examples/todomvc/app.roc
  scripts/roc-build-app.sh "$roc" size "$src" build/w0-rel-size/$app.wasm release || exit 1
  scripts/roc-build-app.sh "$roc" size experiments/w0-labels/$app/app.roc build/w0-ops-size/$app.wasm release-ops || exit 1
  scripts/roc-build-app.sh "$roc" size experiments/w0-labels/$app/app.roc build/w0-chk-size/$app.wasm ops || exit 1
done
pw=$root/tools/playwright/node_modules
export PLAYWRIGHT_BROWSERS_PATH=$root/tools/ms-playwright SHP_PLAYWRIGHT=$pw/playwright/index.mjs
export PATH="$(dirname "$roc"):$pw/.bin:$PATH" JOY_E2E_URL="http://127.0.0.1:$((port + 2))" JOY_OPT=w0-chk-size TODOMVC_ADD_CALLS=13
node platforms/shpadoinkle/www/serve.mjs "$port" w0-rel-size >/dev/null 2>&1 & s1=$!
node platforms/shpadoinkle/www/serve.mjs "$((port + 1))" w0-ops-size >/dev/null 2>&1 & s2=$!
node platforms/shpadoinkle/www/serve.mjs "$((port + 2))" w0-chk-size >/dev/null 2>&1 & s3=$!
trap 'kill $s1 $s2 $s3 2>/dev/null || true' EXIT
for p in "$port" "$((port + 1))" "$((port + 2))"; do
  for _ in $(seq 100); do curl -sf -o /dev/null "http://127.0.0.1:$p/todomvc/" && break; sleep 0.1; done
done
sed "s#for (const \[name, \[ready, steps\]\] of Object.entries(apps)) {#for (const [name, [ready, steps]] of Object.entries(apps).filter(([n]) => n !== 'jsbench')) {#" \
  scripts/shpc-ops-diff.mjs > "$TMPDIR/w0diff.mjs"
timeout 300 node "$TMPDIR/w0diff.mjs" "http://127.0.0.1:$port" "http://127.0.0.1:$((port + 1))"
for t in examples/todomvc/tests/*_test.roc tests/e2e/stress_test.roc; do
  if res=$(timeout 300 "$roc" --opt=speed "$t" 2>&1); then echo "PASS $t"; else echo "FAIL $t"; printf '%s\n' "$res" | tail -4; fi
done
