#!/usr/bin/env bash
# The 64-bit block handles of the web host (BL2, cases H5 and H6 of blocks_test.mjs): the
# release wasm of tests/web/blocks/app.roc, driven in node with no DOM.
# Usage: tests/web/blocks/run.sh <roc> <opt> [out dir]. Run from the repo root after
# `zig build host boink` (zig build blocks-test does both).
set -u
roc=$1 opt=$2 out=${3:-build/blocks}
export BOINK=${BOINK:-zig-out/bin/boink}
mkdir -p "$out"
scripts/roc-build-app.sh "$roc" "$opt" tests/web/blocks/app.roc "$out/blocks.wasm" release || { echo "blocks: FAIL build"; exit 1; }
# H6 grows the wasm memory to about 0.5 GiB; node's own heap stays small.
timeout 120 node tests/web/blocks/blocks_test.mjs "$out/blocks.wasm"
