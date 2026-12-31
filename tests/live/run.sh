#!/usr/bin/env bash
# The tests of packages/live: a game that goes on while its author changes it in `boink dev`.
# Usage: tests/live/run.sh ROC
#
# | Test | Checks |
# | --- | --- |
# | roc test, mutants.py | which entities go on, enter or go |
# | `boink check` | the games get each package from one folder |
# | release.py | a release build of a game with `live` and `keep` is the same program as one without them |
# | items.py | the rows of a level from the store of items are those of the whole file, also after random edits |
# | live.mjs | yard/ under `boink dev` in headless Chromium. No Playwright: it does not run |
# | mood.mjs | mood/ takes the value of a plugin's module, in Chromium, on Blitz and on DVUI |
# | field.mjs | the same for a map of areas, with the picture on the GPU |
# | field_dvui.py | the same as a DVUI app. Without `zig build -Dgpu dvui-spec-host` and `media-libs` it does not run |
#
# It needs the checkout of scripts/fetch-rocconstein.sh, and `zig build host boink plugin-host`.
set -euo pipefail
cd "$(dirname "$0")/../.."
[ $# = 1 ] || { echo "usage: tests/live/run.sh ROC" >&2; exit 2; }
roc=$1
bash scripts/roc-ok.sh "$roc" test packages/live/main.roc
python3 -I tests/live/mutants.py "$roc"
for app in yard/app field/app field/dvui; do
  said=$(timeout 600 zig-out/bin/boink check --roc="$roc" "tests/live/$app.roc" 2>&1) || [ $? = 2 ] || { printf '%s\n' "$said" >&2; exit 1; }
  ! grep -A8 "ONE PACKAGE IN TWO FOLDERS" <<<"$said" >&2 || { echo "live: $app gets one package from two folders, and roc crashes on that" >&2; exit 1; }
done
python3 -I tests/live/items.py zig-out/bin/boink "$roc"
python3 -I tests/live/release.py zig-out/bin/boink "$roc"
node=tools/node/bin/node
[ -x "$node" ] || node=node
bash scripts/roc-ok.sh "$roc" test tests/live/mood/plugin/main.roc
if [ -f platforms/blitz/targets/x64glibc/libhost.a ]; then "$node" tests/live/mood.mjs zig-out/bin/boink "$roc" blitz; else echo "live mood blitz: skipped (not passed): no host of scripts/blitz.sh host"; fi
if [ -f zig-out/dvui-spec-host/libboink_gpu.so ]; then "$node" tests/live/mood.mjs zig-out/bin/boink "$roc" dvui; python3 -I tests/live/field_dvui.py zig-out/bin/boink "$roc"; else echo "live dvui: skipped (not passed): no zig-out/dvui-spec-host"; fi
export PW=$PWD/tools/playwright/node_modules/playwright/index.mjs PLAYWRIGHT_BROWSERS_PATH=$PWD/tools/ms-playwright
[ -f "$PW" ] || { echo "live web: skipped (not passed): no Playwright (scripts/fetch-tools.sh)"; exit 0; }
"$node" tests/live/live.mjs zig-out/bin/boink "$roc"
"$node" tests/live/field.mjs zig-out/bin/boink "$roc"
"$node" tests/live/mood.mjs zig-out/bin/boink "$roc" web
