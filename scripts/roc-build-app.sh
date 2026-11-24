#!/usr/bin/env bash
# Build one app to wasm. Usage: roc-build-app.sh <roc> <opt> <app.roc> <out.wasm> [release|release-ops|ops|release-nosets]
# `release`: a Boink app without the render law check and the debug check:
# the platform is replaced by platforms/web/release.roc,
# which links the release host and uses platforms/web/law/release/. An app on
# the gates flavor (platforms/web/gates.roc) gets gates-release.roc.
# `release-ops`: `release`, and the host gets the op list the app's template
# module emits (`ops`, docs/TEMPLATES_DESIGN.md 5.10) in place of `Template.lower(view)`,
# and no static render, so the app's `view` is not built.
# The app exposes `ops` too (a template app: `Foo.ops`). The platform is platforms/web/release-ops.roc.
# `ops`: the same on the check platform (ops.roc): the host
# gets `ops`, with the read and write sets of the template (5.11), and the render law
# and the debug check stay, so the check verifies each refresh that skipped a hole.
# Every host reads the sets (docs/BOINK_WRITES.md W6), so these flavors swap only
# the view; an L3 app needs neither, as its view is lowered with its labels. A template
# app gets them by default (W7): no flavor is `ops`, `release` is `release-ops`.
# `release-nosets` (test only): `release` on the host without the read and write sets
# (platforms/web/nosets-release.roc), the baseline of
# scripts/boink-ops-diff.sh and scripts/l3-sets.sh.
# zig build makes every platform flavor (zig/boink/src/flavor.zig, docs/BUILD_FLAVORS.md).
# Run from the repo root.
#
# roc exits 0 even when it reports errors, and 2 when it only warns. So the
# summary line decides. Allowed warnings: `dbg` in an optimized build
# (reference/joy/examples/logging.roc keeps one on purpose), and warnings in
# downloaded releases.
set -u
roc=$1 opt=$2 src=$3 out=$4 flavor=${5:-}
extra=()
app_dir=$(dirname "$src")
# A template app (an app directory with .boink files) is always built the ops way (W7):
# no flavor is `ops`, `release` is `release-ops`. Its view is lowered only in the
# test-only `release-nosets` flavor (the baseline of scripts/boink-ops-diff.sh) and
# for the render law of the check host. A template app has no static render in a
# release build, so no `<!--ssr-->` page (scripts/prerender.mjs).
template=0
if [ "$app_dir" != examples ] && compgen -G "$app_dir/*.boink" >/dev/null; then
  template=1
  grep -q 'platforms/web/gates\.roc"' "$src" && { echo "$src: a template app has no gates flavor" >&2; exit 1; }
  case $flavor in
  "") flavor=ops ;;
  release) flavor=release-ops ;;
  esac
fi
# The platform flavor (docs/BUILD_FLAVORS.md): the axes from the flavor word and the app,
# the file name from boink's table (`boink flavor --pick`). zig build makes every flavor
# file; this script writes none.
# `keep` (dev mode level 3, docs/DEV-MODEL-KEEP.md 7.1): an app that exposes `keep` gets,
# on a check flavor, a platform that requires `keep : Ctx.Keep(Model)` and calls it from
# roc_keep_save and roc_keep_load, where the others say "no keep". A release flavor
# ignores `keep`, so the release wasm does not change.
gates=0
grep -q 'platforms/web/gates\.roc"' "$src" && gates=1
case $flavor in
"") axes= ;;
ops) axes=ops ;;
release) axes=release ;;
release-ops) axes=ops,release ;;
release-nosets)
  [ $gates = 0 ] || { echo "$src: no release-nosets flavor for a gates app" >&2; exit 1; }
  axes=release,nosets ;;
*) echo "$src: unknown flavor $flavor" >&2; exit 1 ;;
esac
[ $gates = 0 ] || axes=${axes:+$axes,}gates
if { [ "$flavor" = "" ] || [ "$flavor" = ops ]; } && grep -qE '^app \[([^]]*[ ,])?keep[],]' "$src"; then
  axes=${axes:+$axes,}keep
fi
if [ -n "$axes" ]; then
  boink=${BOINK:-zig-out/bin/boink}
  [ -x "$boink" ] || { echo "$src: the $flavor flavor needs boink (its flavor table): run zig build boink first" >&2; exit 1; }
  file=$("$boink" flavor --pick --platform=web --axes="$axes") || exit 1
  named=main
  [ $gates = 0 ] || named=gates
  if [ "$file" != "$named.roc" ]; then
    [ -f "platforms/web/$file" ] || { echo "platforms/web/$file is missing: run zig build first (it makes the platform flavors)" >&2; exit 1; }
    extra=(--replace-dep "./platforms/web/$named.roc" "./platforms/web/$file")
  fi
fi
# Templates (layer 4, docs/TEMPLATES_DESIGN.md): an app directory with .boink files is
# built by boink, which compiles the templates into a copy of the app
# (<app dir>/.boink/<app>/), runs roc build there and maps roc's errors back to the
# .boink and .roc files (docs/TEMPLATES_DESIGN.md 6). zig build sets BOINK.
build=("$roc" build)
if [ $template = 1 ]; then
  boink=${BOINK:-zig-out/bin/boink}
  if [ ! -x "$boink" ]; then
    echo "$app_dir has .boink templates: run zig build boink first" >&2
    exit 1
  fi
  build=("$boink" build --roc="$roc")
fi
mkdir -p "$(dirname "$out")"
rm -f "$out"
# The stack size must match STACK_SIZE in reference/joy/host/host.zig.
output=$("${build[@]}" --opt="$opt" --target=wasm32 --wasm-memory=0 --wasm-stack-size=1048576 \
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
