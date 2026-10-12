#!/usr/bin/env bash
# Build one app to wasm. Usage: roc-build-app.sh <roc> <opt> <app.roc> <out.wasm> [release]
# `release`: a Shpadoinkle app without the render law check and the debug check:
# the platform is replaced by shpadoinkle/platform/release.roc (made by build.zig),
# which links the release host and uses shpadoinkle/law/release/.
# Run from the repo root.
#
# roc exits 0 even when it reports errors, and 2 when it only warns. So the
# summary line decides. The one allowed warning is `dbg` in an optimized
# build (platform/examples/logging.roc keeps one on purpose).
set -u
roc=$1 opt=$2 src=$3 out=$4 flavor=${5:-}
extra=()
if [ "$flavor" = release ]; then
  extra=(--replace-dep ./shpadoinkle/platform/main.roc ./shpadoinkle/platform/release.roc)
fi
mkdir -p "$(dirname "$out")"
rm -f "$out"
# The stack size must match STACK_SIZE in platform/host/host.zig.
output=$("$roc" build --opt="$opt" --target=wasm32 --wasm-memory=0 --wasm-stack-size=1048576 \
  --no-cache "${extra[@]}" --output="$out" "$src" 2>&1)
summary=$(printf '%s\n' "$output" | grep -E '[0-9]+ errors? and [0-9]+ warnings?' | tail -1)
errors=$(printf '%s\n' "$summary" | grep -oE '^[^0-9]*[0-9]+' | grep -oE '[0-9]+$')
warnings=$(printf '%s\n' "$summary" | grep -oE '[0-9]+ warnings?' | grep -oE '^[0-9]+')
allowed=$(printf '%s\n' "$output" | grep -ci 'in optimized build')
if [ -n "$summary" ] && [ "${errors:-1}" -eq 0 ] && [ "${warnings:-1}" -eq "$allowed" ] && [ -f "$out" ]; then
  exit 0
fi
printf '%s\n' "$output" >&2
echo "roc build failed for $src" >&2
exit 1
