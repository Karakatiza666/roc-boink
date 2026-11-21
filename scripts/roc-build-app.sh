#!/usr/bin/env bash
# Build one app to wasm. Usage: roc-build-app.sh <roc> <opt> <app.roc> <out.wasm> [release]
# `release`: a Shpadoinkle app without the render law check and the debug check:
# the platform is replaced by platforms/shpadoinkle/release.roc (made by build.zig),
# which links the release host and uses platforms/shpadoinkle/law/release/. An app on
# the gates flavor (platforms/shpadoinkle/gates.roc) gets gates-release.roc.
# Run from the repo root.
#
# roc exits 0 even when it reports errors, and 2 when it only warns. So the
# summary line decides. Allowed warnings: `dbg` in an optimized build
# (reference/joy/examples/logging.roc keeps one on purpose), and warnings in
# downloaded releases.
set -u
roc=$1 opt=$2 src=$3 out=$4 flavor=${5:-}
extra=()
if [ "$flavor" = release ]; then
  if grep -q 'platforms/shpadoinkle/gates\.roc"' "$src"; then
    extra=(--replace-dep ./platforms/shpadoinkle/gates.roc ./platforms/shpadoinkle/gates-release.roc)
  else
    extra=(--replace-dep ./platforms/shpadoinkle/main.roc ./platforms/shpadoinkle/release.roc)
  fi
fi
# Templates (layer 4, docs/SHPC_DESIGN.md): an app directory with .shp files gets
# them compiled to Foo.roc next to each Foo.shp first. zig build sets SHPC.
app_dir=$(dirname "$src")
if [ "$app_dir" != examples ] && compgen -G "$app_dir/*.shp" >/dev/null; then
  shpc=${SHPC:-zig-out/bin/shpc}
  if [ ! -x "$shpc" ]; then
    echo "$app_dir has .shp templates: run zig build shpc first" >&2
    exit 1
  fi
  "$shpc" build "$app_dir" || { echo "shpc failed for $app_dir" >&2; exit 1; }
fi
mkdir -p "$(dirname "$out")"
rm -f "$out"
# The stack size must match STACK_SIZE in reference/joy/host/host.zig.
output=$("$roc" build --opt="$opt" --target=wasm32 --wasm-memory=0 --wasm-stack-size=1048576 \
  --no-cache "${extra[@]}" --output="$out" "$src" 2>&1)
summary=$(printf '%s\n' "$output" | grep -E '[0-9]+ errors? and [0-9]+ warnings?' | tail -1)
errors=$(printf '%s\n' "$summary" | grep -oE '^[^0-9]*[0-9]+' | grep -oE '[0-9]+$')
warnings=$(printf '%s\n' "$summary" | grep -oE '[0-9]+ warnings?' | grep -oE '^[0-9]+')
allowed=$(printf '%s\n' "$output" | grep -ci 'in optimized build')
# A warning in a downloaded release (roc/packages/<hash>/) is not ours to fix
# and does not stop the build (joy-html 0.17.0 shadows names on newer nightlies).
upstream=$(printf '%s\n' "$output" | grep -cE '^── ● .*roc/packages/[A-Za-z0-9]+/')
allowed=$((allowed + upstream))
if [ -n "$summary" ] && [ "${errors:-1}" -eq 0 ] && [ "${warnings:-1}" -eq "$allowed" ] && [ -f "$out" ]; then
  exit 0
fi
printf '%s\n' "$output" >&2
echo "roc build failed for $src" >&2
exit 1
