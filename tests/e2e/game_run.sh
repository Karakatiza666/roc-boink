#!/usr/bin/env bash
# What only a page shows of a game: input, sound and hidden tabs, in headless Chromium.
# - game_input_web.mjs: each kind of input through to the game of game_input_app.roc,
# - game_rebind_web.mjs: a rebinding that survives a reload (game_rebind_app.roc),
# - game_lines_web.mjs: the `dbg` lines of turns that change nothing (game_lines_app.roc),
# - game_audio_web.mjs: the sound of examples/dots of the engine.
# Usage: tests/e2e/game_run.sh [minutes of music]. The engine checkout is .tmp/rocconstein
# (scripts/fetch-rocconstein.sh). Needs `zig build host boink`. Work files: a new folder of each run in
# .tmp/ here and in the engine, removed at its end.
set -euo pipefail
root=$(cd "$(dirname "$0")/../.." && pwd)
cd "$root"
. scripts/roc-env.sh
minutes=${1:-0.5}
roc=$root/tools/roc/roc
node=$root/tools/node/bin/node
[ -x "$node" ] || node=node
export PW=$root/tools/playwright/node_modules/playwright/index.mjs PLAYWRIGHT_BROWSERS_PATH=$root/tools/ms-playwright
engine=$(cd .tmp/rocconstein && pwd -P)
# Each run has folders of its own: runs at the same time do not remove the files of each other.
mkdir -p "$root/.tmp" "$engine/.tmp"
work=$(mktemp -d "$root/.tmp/game-e2e.XXXXXX")
dots=
trap 'rm -rf "$work" ${dots:+"$dots"}' EXIT
dots=$(mktemp -d "$engine/.tmp/game-e2e-dots.XXXXXX")

for app in input rebind lines; do
	scripts/roc-build-app.sh "$roc" speed "tests/e2e/game_${app}_app.roc" "$work/$app.wasm"
done
# A copy of the game at the same depth, so that the build leaves the engine checkout as it is.
tar -C "$engine/examples/dots" --exclude=dist --exclude=.boink -cf - . | tar -C "$dots" -xf -
[ -e "$engine/.tmp/roc-boink" ] || ln -s "$root" "$engine/.tmp/roc-boink"
out=$("$root/zig-out/bin/boink" build --roc="$roc" "$dots/app.roc" 2>&1) || true
grep -q '^0 errors and ' <<< "$out" || { echo "$out" >&2; echo "game: examples/dots did not build" >&2; exit 1; }

bad=0
timeout 300 "$node" tests/e2e/game_input_web.mjs platforms/web/www "$work/input.wasm" || bad=1
timeout 100 "$node" tests/e2e/game_rebind_web.mjs platforms/web/www "$work/rebind.wasm" || bad=1
timeout 100 "$node" tests/e2e/game_lines_web.mjs platforms/web/www "$work/lines.wasm" || bad=1
timeout "$(awk "BEGIN { print int($minutes * 60) + 120 }")" "$node" tests/e2e/game_audio_web.mjs "$dots/dist" "$minutes" || bad=1
exit $bad
