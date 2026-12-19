#!/usr/bin/env bash
# Builds tests/web/each_const (an each over constants of the script, a Dict, a Set and a module constant) with
# `boink build` and checks it in headless Chromium. Usage: check.sh <boink> <roc>; run from the repo root.
set -eu
boink=$(realpath "$1"); roc=$(realpath "$2")
cd tests/web/each_const
rm -rf dist site-build .boink
"$boink" build --roc="$roc" app.roc
node check.mjs dist
rm -rf dist site-build .boink
