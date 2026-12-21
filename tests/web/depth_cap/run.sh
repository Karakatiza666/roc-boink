#!/usr/bin/env bash
# The element depth cap of 512 on the web (FX3): the check wasm and the release wasm of
# examples/hydrate_deep_l3, driven in node with no DOM (depth_test.mjs).
# Usage: tests/web/depth_cap/run.sh <roc> <opt> [out dir]. Run from the repo root after
# `zig build host boink` (zig build depth-cap-test does both).
set -u
roc=$1 opt=$2 out=${3:-build/depth_cap}
export BOINK=${BOINK:-zig-out/bin/boink}
mkdir -p "$out"
scripts/roc-build-app.sh "$roc" "$opt" examples/hydrate_deep_l3/app.roc "$out/check.wasm" || { echo "depth_cap: FAIL build (check)"; exit 1; }
scripts/roc-build-app.sh "$roc" "$opt" examples/hydrate_deep_l3/app.roc "$out/release.wasm" release || { echo "depth_cap: FAIL build (release)"; exit 1; }
timeout 120 node tests/web/depth_cap/depth_test.mjs "$out/check.wasm" "$out/release.wasm"
