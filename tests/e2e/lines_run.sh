#!/usr/bin/env bash
# The `dbg` lines of the turns of a frame loop that change nothing on the page (game_lines_app.roc), in headless Chromium.
# Usage: tests/e2e/lines_run.sh ROC, after `zig build host`. Work files: .tmp/lines-e2e/.
set -euo pipefail
cd "$(dirname "$0")/../.."
[ $# = 1 ] || { echo "usage: tests/e2e/lines_run.sh ROC" >&2; exit 2; }
. scripts/roc-env.sh
node=tools/node/bin/node
[ -x "$node" ] || node=node
export PW=$PWD/tools/playwright/node_modules/playwright/index.mjs PLAYWRIGHT_BROWSERS_PATH=$PWD/tools/ms-playwright
mkdir -p .tmp/lines-e2e
scripts/roc-build-app.sh "$1" speed tests/e2e/game_lines_app.roc .tmp/lines-e2e/lines.wasm
timeout 100 "$node" tests/e2e/game_lines_web.mjs platforms/web/www .tmp/lines-e2e/lines.wasm
