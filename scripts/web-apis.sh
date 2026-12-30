#!/usr/bin/env bash
# The browser and device APIs of the web platform in headless Chromium: builds examples/web_apis
# with boink and runs tests/e2e/web_apis.mjs on it.
# Usage: scripts/web-apis.sh [CASE]  (default: all cases; BOINK=<boink>, ROC=<roc>)
# It needs the web host and boink (zig build host boink plugin-host).
set -u
root=$(cd "$(dirname "$0")/.." && pwd)
cd "$root" || exit 1
boink=${BOINK:-$root/zig-out/bin/boink}
roc=${ROC:-$root/tools/roc/roc}
[ -x "$boink" ] || { echo "web-apis: no $boink: run zig build host boink plugin-host first" >&2; exit 1; }
export TMPDIR="$root/.tmp/tmp" PLAYWRIGHT_BROWSERS_PATH="$root/tools/ms-playwright" PW="$root/tools/playwright/node_modules/playwright/index.mjs"
mkdir -p "$TMPDIR"
[ -f "$PW" ] || { echo "web-apis: Playwright not found in tools/ (scripts/fetch-tools.sh)" >&2; exit 1; }
# The check host has the render law.
timeout 600 "$boink" build --check --roc="$roc" examples/web_apis/app.roc > .tmp/web-apis-build.log 2>&1 || {
	echo "web-apis: examples/web_apis did not build" >&2
	cat .tmp/web-apis-build.log >&2
	exit 1
}
port=$(scripts/free-port.sh 1 8900) || exit 1
timeout 300 node tests/e2e/web_apis.mjs "${1:-all}" examples/web_apis/dist "$port"
