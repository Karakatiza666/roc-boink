#!/usr/bin/env bash
# The browser checks of the adapter, in headless Chromium with WebGPU (SwiftShader):
# - the particle cases (particles/): the compute words in core's `Encoder` give the buffers of
#   the CPU executor (tests/gpu/run.mjs of the rocconstein checkout);
# - kit (the games of kit/ on `Kit`): kit/web.mjs, with packs that kit/bake makes,
# - rocks (rocks/app.roc on packages/rocco): rocks/web.mjs, the B0 pass criteria of rocconstein,
#   built with --opt=speed (the pass run) and --opt=dev (counts logged only). The pass run counts
#   2000 frames, so that the script fits the 600 s of a ci.sh job; give 10000 for the bar of B0.
# - phys (phys/app.roc on packages/rocco): phys/web.mjs, the forking physics service
#   (RoccoWorker.phys) with web pools of 1 and 4 lanes and in shuffle mode, against the
#   sequential path.
# Needs scripts/fetch-rocconstein.sh and `zig build host` first. No Playwright: nothing runs.
# Usage: tests/rocco/web.sh [roc] [frames]. Work files: .tmp/rocco-web/.
set -euo pipefail
root=$(cd "$(dirname "$0")/../.." && pwd)
cd "$root"
roc=${1:-tools/roc/roc}
roc=$(cd "$(dirname "$roc")" && pwd)/$(basename "$roc")
frames=${2:-2000}
. scripts/roc-env.sh
pw=$root/tools/playwright/node_modules/playwright/index.mjs
[ -f "$pw" ] || { echo "rocco-web: skipped (not passed): no Playwright (scripts/fetch-tools.sh)"; exit 0; }
node=$root/tools/node/bin/node
[ -x "$node" ] || node=node
export PW=$pw PLAYWRIGHT_BROWSERS_PATH=$root/tools/ms-playwright
work=.tmp/rocco-web
mkdir -p "$work"
bad=0

# -j1: nightly-2026-12-16 can segfault when its threads lower with --specialize=yes. It also
# crashes at random: one retry then.
for attempt in 1 2; do
	status=0
	scripts/roc-ok.sh "$roc" test -j1 $ROC_LOWER --no-cache tests/rocco/particles/main.roc > "$work/particles.txt" 2>&1 || status=$?
	[ "$attempt" = 1 ] && grep -q 'in the Roc compiler' "$work/particles.txt" || break
done
# A case that crashes, or a module that does not compile, must not pass as fewer cases.
[ "$status" = 0 ] || { grep -v 'CASE {' "$work/particles.txt" | tail -40 >&2; echo "rocco-web: roc test of particles failed ($status)" >&2; exit 1; }
timeout 200 "$node" .tmp/rocconstein/tests/gpu/run.mjs "$root" "$work/particles.txt" || bad=1

scripts/roc-ok.sh "$roc" test -j1 $ROC_LOWER --no-cache tests/rocco/kit/bake/main.roc > "$work/packs.txt" 2>&1 || { grep -v 'PACK ' "$work/packs.txt" | tail -40 >&2; echo "rocco-web: the packs did not bake" >&2; exit 1; }
for app in app cove_app; do
	scripts/roc-build-app.sh "$roc" speed "tests/rocco/kit/$app.roc" "$work/kit-$app.wasm" || { echo "rocco-web: kit/$app.roc did not build" >&2; exit 1; }
done
# What only `boink dev` does (packages/devmode): the reload of packs, and the messages for a model whose
# pack nothing loads, for a picture with too many draws or lamps, for a spot too wide for a shadow and for a game
# in 3D with no scenery. It builds with `on/`, and a release build has no byte of it.
rm -f "$work/kit-dev.wasm"
"$roc" build $ROC_LOWER --opt=speed --target=wasm32 --wasm-stack-size=1048576 --no-cache --replace-dep ./packages/devmode/main.roc ./packages/devmode/on/main.roc \
	--output="$work/kit-dev.wasm" tests/rocco/kit/app.roc > "$work/kit-dev.txt" 2>&1 || true
grep -q '^0 errors' "$work/kit-dev.txt" || { tail -20 "$work/kit-dev.txt" >&2; echo "rocco-web: the build of boink dev has errors" >&2; bad=1; }
for mark in 'the new assets do not fit' 'has no picture, because nothing loads the pack' 'draws or lamps: it can have' 'has no shadow, because its' 'draws in 3D and has no scenery'; do
	grep -qaF "$mark" "$work/kit-dev.wasm" || { tail -20 "$work/kit-dev.txt" >&2; echo "rocco-web: the build of boink dev has no text \"$mark\"" >&2; bad=1; }
	! grep -qaF "$mark" "$work/kit-app.wasm" || { echo "rocco-web: the release build has the text \"$mark\"" >&2; bad=1; }
done
# A game without `troops` in its spec has no shader of a crowd.
for app in app cove_app; do
	! grep -qaF 'fn vertex_troop' "$work/kit-$app.wasm" || { echo "rocco-web: kit/$app.roc has the shaders of troops" >&2; bad=1; }
	# One without `net` has no line to a relay.
	! grep -qaF 'the game left the room of the relay' "$work/kit-$app.wasm" || { echo "rocco-web: kit/$app.roc has the code of net" >&2; bad=1; }
	! grep -qaF 'the rows of a table must have the same count of numbers' "$work/kit-$app.wasm" || { echo "rocco-web: kit/$app.roc has the code of snapshots" >&2; bad=1; }
done
timeout 300 "$node" tests/rocco/kit/web.mjs "$work/kit-app.wasm" "$work/kit-cove_app.wasm" "$work/packs.txt" || bad=1

for opt in speed dev; do
	scripts/roc-build-app.sh "$roc" $opt tests/rocco/rocks/app.roc "$work/rocks-$opt.wasm" || { echo "rocco-web: rocks did not build ($opt)" >&2; exit 1; }
done
timeout 400 "$node" tests/rocco/rocks/web.mjs "$work/rocks-speed.wasm" "$frames" || bad=1
timeout 200 "$node" tests/rocco/rocks/web.mjs "$work/rocks-dev.wasm" 600 dev || bad=1

scripts/roc-build-app.sh "$roc" speed tests/rocco/phys/app.roc "$work/phys-speed.wasm" || { echo "rocco-web: phys did not build" >&2; exit 1; }
timeout 300 "$node" tests/rocco/phys/web.mjs platforms/web/www "$work/phys-speed.wasm" || bad=1
exit $bad
