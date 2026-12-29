#!/usr/bin/env bash
# What only a page shows of a game: input, sound and hidden tabs, in headless Chromium.
# - game_input_web.mjs: each kind of input through to the game of game_input_app.roc,
# - game_rebind_web.mjs: a rebinding that survives a reload (game_rebind_app.roc),
# - game_audio_web.mjs: the sound of examples/dots of the engine.
# Usage: tests/e2e/game_run.sh [minutes of music]. The engine checkout is .tmp/rocconstein
# (scripts/fetch-rocconstein.sh). Needs `zig build host boink`. Work files: .tmp/game-e2e/.
set -euo pipefail
root=$(cd "$(dirname "$0")/../.." && pwd)
cd "$root"
. scripts/roc-env.sh
minutes=${1:-0.5}
roc=$root/tools/roc/roc
node=$root/tools/node/bin/node
[ -x "$node" ] || node=node
export PW=$root/tools/playwright/node_modules/playwright/index.mjs PLAYWRIGHT_BROWSERS_PATH=$root/tools/ms-playwright
work=$root/.tmp/game-e2e
engine=$(cd .tmp/rocconstein && pwd -P)
mkdir -p "$work"

for app in input rebind; do
	scripts/roc-build-app.sh "$roc" speed "tests/e2e/game_${app}_app.roc" "$work/$app.wasm"
done
# A copy of the game at the same depth, so that the build leaves the engine checkout as it is.
rm -rf "$engine/.tmp/game-e2e-dots"
mkdir -p "$engine/.tmp/game-e2e-dots"
tar -C "$engine/examples/dots" --exclude=dist --exclude=.boink -cf - . | tar -C "$engine/.tmp/game-e2e-dots" -xf -
[ -e "$engine/.tmp/roc-boink" ] || ln -s "$root" "$engine/.tmp/roc-boink"
out=$("$root/zig-out/bin/boink" build --roc="$roc" "$engine/.tmp/game-e2e-dots/app.roc" 2>&1) || true
grep -q '^0 errors and 0 warnings' <<< "$out" || { echo "$out" >&2; echo "game: examples/dots did not build" >&2; exit 1; }

bad=0
timeout 300 "$node" tests/e2e/game_input_web.mjs platforms/web/www "$work/input.wasm" || bad=1
timeout 100 "$node" tests/e2e/game_rebind_web.mjs platforms/web/www "$work/rebind.wasm" || bad=1
timeout "$(awk "BEGIN { print int($minutes * 60) + 120 }")" "$node" tests/e2e/game_audio_web.mjs "$engine/.tmp/game-e2e-dots/dist" "$minutes" || bad=1
exit $bad
