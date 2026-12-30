#!/usr/bin/env bash
# The tests of packages/live: a game that goes on while its author changes it in `boink dev`.
# Usage: tests/live/run.sh ROC
#
# | Test | Checks |
# | --- | --- |
# | roc test, mutants.py | which entities go on, enter or go |
# | release.py | a release build of yard/ has the same bytes with and without `live` and `keep`, but for a few |
# | live.mjs | yard/ under `boink dev` in headless Chromium. No Playwright: it does not run |
#
# It needs the checkout of scripts/fetch-rocconstein.sh, and `zig build host boink plugin-host`.
set -euo pipefail
cd "$(dirname "$0")/../.."
[ $# = 1 ] || { echo "usage: tests/live/run.sh ROC" >&2; exit 2; }
roc=$1
bash scripts/roc-ok.sh "$roc" test packages/live/main.roc
python3 -I tests/live/mutants.py "$roc"
python3 -I tests/live/release.py zig-out/bin/boink "$roc"
export PW=$PWD/tools/playwright/node_modules/playwright/index.mjs PLAYWRIGHT_BROWSERS_PATH=$PWD/tools/ms-playwright
[ -f "$PW" ] || { echo "live web: skipped (not passed): no Playwright (scripts/fetch-tools.sh)"; exit 0; }
node=tools/node/bin/node
[ -x "$node" ] || node=node
"$node" tests/live/live.mjs zig-out/bin/boink "$roc"
