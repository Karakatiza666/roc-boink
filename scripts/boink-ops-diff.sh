#!/usr/bin/env bash
# The release flavor of a template app (its `ops`) against the release flavor without the read and write sets
# (`release-nosets`, the test-only host of docs/BOINK_WRITES.md W6) for the template apps
# (docs/TEMPLATES_DESIGN.md 5.10): builds examples/{todomvc,jsbench,stress} both ways
# into build/boink-rel-<opt>/ and build/boink-ops-<opt>/ (under their own names,
# todomvc and so on; serve.mjs gives todomvc the page files of examples/todomvc/www), serves each on its own port
# and runs scripts/boink-ops-diff.mjs. Usage: boink-ops-diff.sh <roc> <opt> <port>
# (uses <port> and <port>+1). Run from the repo root after zig build (platform flavors).
set -u
root=$(cd "$(dirname "$0")/.." && pwd)
roc=$(cd "$(dirname "$1")" && pwd)/$(basename "$1")
opt=$2 port=$3
cd "$root"
export TMPDIR=$root/.tmp/tmp
mkdir -p "$TMPDIR"
pw="$root/tools/playwright/node_modules"
[ -d "$pw/playwright" ] || { echo "Playwright not found in tools/. Run scripts/fetch-tools.sh (needs npm)." >&2; exit 1; }
for app in todomvc jsbench stress; do
  scripts/roc-build-app.sh "$roc" "$opt" "examples/${app}/app.roc" "build/boink-rel-$opt/${app}.wasm" release-nosets || exit 1
  scripts/roc-build-app.sh "$roc" "$opt" "examples/${app}/app.roc" "build/boink-ops-$opt/${app}.wasm" release || exit 1
done
export PLAYWRIGHT_BROWSERS_PATH="$root/tools/ms-playwright" BOINK_PLAYWRIGHT="$pw/playwright/index.mjs"
node platforms/web/www/serve.mjs "$port" "boink-rel-$opt" >/dev/null 2>&1 9>&- &
s1=$!
node platforms/web/www/serve.mjs "$((port + 1))" "boink-ops-$opt" >/dev/null 2>&1 9>&- &
s2=$!
trap 'kill $s1 $s2 2>/dev/null || true' EXIT
for p in "$port" "$((port + 1))"; do
  for _ in $(seq 100); do curl -sf -o /dev/null "http://127.0.0.1:$p/todomvc/" && break; sleep 0.1; done
done
BOINK_DIFF_APPS="todomvc jsbench stress" timeout 300 node scripts/boink-ops-diff.mjs "http://127.0.0.1:$port" "http://127.0.0.1:$((port + 1))"
