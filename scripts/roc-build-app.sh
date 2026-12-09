#!/usr/bin/env bash
# Build one app to wasm. Usage: roc-build-app.sh <roc> <opt> <app.roc> <out.wasm> [release|release-ops|ops|release-nosets|keep]
# `release`: a Boink app without the render law check and the debug check:
# the platform is replaced by platforms/web/release.roc,
# which links the release host and uses platforms/web/law/release/.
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
# `keep` (test only, dev mode level 3, docs/DEV-MODEL-KEEP.md 7.1): the check flavor that
# requires `keep : Ctx.Keep(Model)` (keep.roc; ops-keep.roc for a template app). Only this
# word and `boink dev` (`boink build --dev-keep`) choose it (docs/BUILD_FLAVORS.md, S7).
# zig build makes every platform flavor (zig/boink/src/flavor.zig, docs/BUILD_FLAVORS.md).
# Run from the repo root.
#
# roc exits 1 on an error but still writes the output, and 2 when it only warns. So the
# summary line decides, not the output. Allowed warnings: `dbg` in an optimized build, and warnings
# in downloaded releases.
. "$(dirname "$0")/roc-env.sh"
set -u
roc=$1 opt=$2 src=$3 out=$4 flavor=${5:-}
extra=()
app_dir=$(dirname "$src")
# A template app (an app directory with .boink files, or with a Build.roc whose plugins
# make them, PL1) is always built the ops way (W7):
# no flavor is `ops`, `release` is `release-ops`. Its view is lowered only in the
# test-only `release-nosets` flavor (the baseline of scripts/boink-ops-diff.sh) and
# for the render law of the check host. A template app has no static render in a
# release build, so no `<!--ssr-->` page (scripts/prerender.mjs).
template=0
if [ "$app_dir" != examples ] && { compgen -G "$app_dir/*.boink" >/dev/null || [ -f "$app_dir/Build.roc" ]; }; then
  template=1
  case $flavor in
  "") flavor=ops ;;
  release) flavor=release-ops ;;
  keep) flavor=ops-keep ;;
  esac
fi
# An app that exposes `ops` with no .boink files (an op list written by hand, as
# examples/derived.roc, step K1) is built the ops way too, with roc build.
if [ $template = 0 ] && grep -qE '^app \[[^]]*\bops\b' "$src"; then
  case $flavor in
  "") flavor=ops ;;
  release) flavor=release-ops ;;
  keep) flavor=ops-keep ;;
  esac
fi
# The platform flavor (docs/BUILD_FLAVORS.md): the axes from the flavor word and the app,
# the file name from boink's table (`boink flavor --pick`). zig build makes every flavor
# file; this script writes none.
case $flavor in
"") axes= ;;
ops) axes=ops ;;
release) axes=release ;;
release-ops) axes=ops,release ;;
release-nosets) axes=release,nosets ;;
keep) axes=keep ;;
ops-keep) axes=ops,keep ;;
*) echo "$src: unknown flavor $flavor" >&2; exit 1 ;;
esac
if [ -n "$axes" ]; then
  boink=${BOINK:-zig-out/bin/boink}
  [ -x "$boink" ] || { echo "$src: the $flavor flavor needs boink (its flavor table): run zig build boink first" >&2; exit 1; }
  file=$("$boink" flavor --pick --platform=web --axes="$axes") || exit 1
  if [ "$file" != main.roc ]; then
    [ -f "platforms/web/$file" ] || { echo "platforms/web/$file is missing: run zig build first (it makes the platform flavors)" >&2; exit 1; }
    extra=(--replace-dep ./platforms/web/main.roc "./platforms/web/$file")
  fi
fi
# Templates (layer 4, docs/TEMPLATES_DESIGN.md): an app directory with .boink files is
# built by boink, which compiles the templates into a copy of the app
# (<app dir>/.boink/<app>/), runs roc build there and maps roc's errors back to the
# .boink and .roc files (docs/TEMPLATES_DESIGN.md 6). zig build sets BOINK.
build=("$roc" build $ROC_LOWER)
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
# The stack size must match STACK_SIZE in hostlib/canary.zig. No --wasm-memory: Roc sizes the
# initial memory from the data segments and the stack (zig/boink/src/dev.zig passes the same flags).
output=$("${build[@]}" --opt="$opt" --target=wasm32 --wasm-stack-size=1048576 \
  --no-cache ${extra[@]+"${extra[@]}"} --output="$out" "$src" 2>&1)
summary=$(printf '%s\n' "$output" | grep -E '[0-9]+ errors? and [0-9]+ warnings?' | tail -1)
errors=$(printf '%s\n' "$summary" | grep -oE '^[^0-9]*[0-9]+' | grep -oE '[0-9]+$')
warnings=$(printf '%s\n' "$summary" | grep -oE '[0-9]+ warnings?' | grep -oE '^[0-9]+')
allowed=$(printf '%s\n' "$output" | grep -ci 'in optimized build')
# A warning in a downloaded release (roc/packages/<hash>/) is not ours to fix
# and does not stop the build.
upstream=$(printf '%s\n' "$output" | grep -cE '^── ● .*roc/packages/[A-Za-z0-9]+/')
allowed=$((allowed + upstream))
if [ -n "$summary" ] && [ "${errors:-1}" -eq 0 ] && [ "${warnings:-1}" -eq "$allowed" ] && [ -f "$out" ]; then
  exit 0
fi
printf '%s\n' "$output" >&2
echo "roc build failed for $src" >&2
exit 1
