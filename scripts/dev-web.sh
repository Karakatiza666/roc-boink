#!/usr/bin/env bash
# The D1 and D2 gates of `shpc dev` on the web host (docs/SHPC_DESIGN.md 12.1):
# tests/e2e/dev_web.mjs edits copies of examples/todomvc (L3) and examples/todomvc_shp (a
# template) while `shpc dev` serves them, in headless Chromium.
# Usage: dev-web.sh <roc> <port> (uses <port> and <port>+1). Run from the repo root after
# zig build host shpc (SHPC: another shpc; level 2 needs platforms/shpadoinkle/dev.roc). The copies are .tmp/dev-web-l3/ and .tmp/dev-web-shp/:
# two levels deep, as examples/<app>/, so the relative paths of the app headers hold. The
# terminal of each `shpc dev` is .tmp/dev-web-l3.log and .tmp/dev-web-shp.log (not in the
# app directory, which shpc dev watches).
set -u
root=$(cd "$(dirname "$0")/.." && pwd)
roc=$(cd "$(dirname "$1")" && pwd)/$(basename "$1")
port=$2
cd "$root"
export TMPDIR=$root/.tmp/tmp
mkdir -p "$TMPDIR"
shpc=${SHPC:-zig-out/bin/shpc}
[ -x "$shpc" ] || { echo "no $shpc: run zig build shpc first" >&2; exit 1; }
[ -f platforms/shpadoinkle/dev.roc ] || { echo "no platforms/shpadoinkle/dev.roc: run zig build host first" >&2; exit 1; }
pw="$root/tools/playwright/node_modules"
[ -x "$pw/.bin/playwright" ] || { echo "Playwright not found in tools/. Run scripts/fetch-tools.sh (needs npm)." >&2; exit 1; }

l3=.tmp/dev-web-l3 tpl=.tmp/dev-web-shp
for d in "$l3" "$tpl"; do
  mkdir -p "$d"
  # A copy of an app is made new; its .shpc/ (builds) stays.
  find "$d" -maxdepth 1 -type f -delete
done
cp examples/todomvc/app.roc "$l3/" && cp -r examples/todomvc/www "$l3/"
cp examples/todomvc_shp/app.roc examples/todomvc_shp/TodoMvc.shp "$tpl/"

pids=()
trap 'kill "${pids[@]}" 2>/dev/null || true' EXIT
dev() { # dir port: shpc dev in the background, with a time limit; wait for its first build
  "$shpc" dev --roc="$roc" --port="$2" --max-seconds=240 "$1/app.roc" > "$1.log" 2>&1 &
  pids+=($!)
  for _ in $(seq 600); do
    grep -q 'build 1 ok' "$1.log" && return
    grep -q 'build 1 failed\|did not start\|already in use' "$1.log" && break
    sleep 0.1
  done
  cat "$1.log" >&2
  echo "shpc dev for $1 did not make its first build" >&2
  exit 1
}
dev "$l3" "$port"
dev "$tpl" "$((port + 1))"
bad=0
PW="$pw/playwright/index.mjs" PLAYWRIGHT_BROWSERS_PATH="$root/tools/ms-playwright" \
  timeout 200 node tests/e2e/dev_web.mjs "http://127.0.0.1:$port/" "$l3" "http://127.0.0.1:$((port + 1))/" "$tpl" || bad=1
# The terminal has each failed build's report too.
for d in "$l3" "$tpl"; do
  if grep -q 'failed in .* ms; the page keeps the last good build' "$d.log"; then
    echo "PASS $d: the terminal shows the failed build"
  else
    echo "FAIL $d: no failed build in the terminal"; bad=1
  fi
done
grep -h 'shpc dev: build' "$l3.log" "$tpl.log"
exit $bad
