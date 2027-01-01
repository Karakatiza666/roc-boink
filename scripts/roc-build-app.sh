#!/usr/bin/env bash
# Build one app to wasm. Usage: roc-build-app.sh <roc> <opt> <app.roc> <out.wasm> [release|release-nosets]
# An app gives `main : App(Model)` (`main = App.{ init!, view(, ops)(, keep) }`, FL1), and the
# platform reads its optional fields: a template app's `ops` (the op list boink emits,
# docs/TEMPLATES_DESIGN.md 5.10) is used in place of lowering `view` at run time, with the
# read and write sets of the template (5.11), and `keep` (dev mode level 3,
# docs/DEV-MODEL-KEEP.md 7.1) only by the check and dev platforms. So the flavor word picks
# the host only:
# no word: the check platform (platforms/web/main.roc), with the render law and the debug
# check, so the check verifies each refresh that skipped a hole.
# `release`: a Boink app without the render law check and the debug check: the platform is
# replaced by platforms/web/release.roc, which links the release host and uses
# platforms/web/law/release/. It never reads `keep`, and a template app (one that gives
# `ops`) has no static render there, so its `view` is not built and it has no `<!--ssr-->`
# page (scripts/prerender.mjs).
# `release-nosets` (test only): `release` on the host without the read and write sets
# (platforms/web/nosets-release.roc), with the view lowered at run time also for a template
# app: the baseline of scripts/boink-ops-diff.sh and scripts/l3-sets.sh.
# zig build makes every platform flavor (zig/boink/src/flavor.zig, docs/BUILD_FLAVORS.md).
# An app that names released roc-boink bundles, itself or in a local package, is built on this tree (source-deps.sh).
# Run from the repo root.
#
# roc exits 1 on an error but still writes the output, and 2 when it only warns. So the
# summary line decides, not the output. Allowed warnings: `dbg` in an optimized build, and warnings
# in downloaded releases.
. "$(dirname "$0")/roc-env.sh"
set -u
roc=$1 opt=$2 src=$3 out=$4 flavor=${5:-}
extra=()
platform=$PWD/platforms/web/main.roc
app_dir=$(dirname "$src")
# A template app (an app directory with .boink files or a routes/ tree (RT3), or with a Build.roc whose plugins
# make them, PL1, or a local package with .boink files in its header) is built by boink.
template=0
if [ "$app_dir" != examples ] && { compgen -G "$app_dir/*.boink" >/dev/null || [ -f "$app_dir/Build.roc" ] || [ -d "$app_dir/routes" ]; }; then
  template=1
fi
for pkg in $(sed -n '1,/^}/p' "$src" | grep -v 'platform' | grep -oE '"[^":]+\.roc"' | tr -d '"'); do
  compgen -G "$app_dir/$(dirname "$pkg")/*.boink" >/dev/null && template=1
done
# The platform flavor (docs/BUILD_FLAVORS.md): the axes from the flavor word, the file name
# from boink's table (`boink flavor --pick`). zig build makes every flavor file; this script
# writes none.
case $flavor in
"") axes= ;;
release) axes=release ;;
release-nosets) axes=release,nosets ;;
*) echo "$src: unknown flavor $flavor (the words are release and release-nosets)" >&2; exit 1 ;;
esac
if [ -n "$axes" ]; then
  boink=${BOINK:-zig-out/bin/boink}
  [ -x "$boink" ] || { echo "$src: the $flavor flavor needs boink (its flavor table): run zig build boink first" >&2; exit 1; }
  file=$("$boink" flavor --pick --platform=web --axes="$axes") || exit 1
  [ -f "platforms/web/$file" ] || { echo "platforms/web/$file is missing: run zig build first (it makes the platform flavors)" >&2; exit 1; }
  extra=(--replace-dep ./platforms/web/main.roc "./platforms/web/$file")
  platform=$PWD/platforms/web/$file
fi
source_deps=$("$(dirname "$0")/source-deps.sh" "$src" "$platform") || exit 1
if [ -n "$source_deps" ]; then
  mapfile -t words <<<"$source_deps"
  # An app that names a released platform has no path of one to replace.
  case $source_deps in *"$platform"*) extra=() ;; esac
  extra+=("${words[@]}")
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
args=(--opt="$opt" --target=wasm32 --wasm-stack-size=1048576 --no-cache ${extra[@]+"${extra[@]}"} --output="$out" "$src")
output=$("${build[@]}" "${args[@]}" 2>&1)
# The jobs of one build can race and crash the compiler (roc-lang/roc#14541), never with one job.
case $output in *"in the Roc compiler"*)
  echo "$src: the Roc compiler crashed, so it builds again with one job" >&2
  rm -f "$out"
  output=$("${build[@]}" --jobs=1 "${args[@]}" 2>&1) ;;
esac
summary=$(printf '%s\n' "$output" | grep -E '[0-9]+ errors? and [0-9]+ warnings?' | tail -1)
errors=$(printf '%s\n' "$summary" | grep -oE '^[^0-9]*[0-9]+' | grep -oE '[0-9]+$')
warnings=$(printf '%s\n' "$summary" | grep -oE '[0-9]+ warnings?' | grep -oE '^[0-9]+')
allowed=$(printf '%s\n' "$output" | grep -ci 'in optimized build')
# A warning in a downloaded release (roc/packages/<hash>/) is not ours to fix
# and does not stop the build.
upstream=$(printf '%s\n' "$output" | grep -cE '^── ● .*roc/packages/[A-Za-z0-9]+/')
# A module of rocconstein whose alias has the name of the module, as `Vec3.Vec3`.
shadowed=$(printf '%s\n' "$output" | grep '^── ● type shadowed' | grep -vc 'roc/packages/')
allowed=$((allowed + upstream + shadowed))
if [ -n "$summary" ] && [ "${errors:-1}" -eq 0 ] && [ "${warnings:-1}" -eq "$allowed" ] && [ -f "$out" ]; then
  exit 0
fi
printf '%s\n' "$output" >&2
echo "roc build failed for $src" >&2
exit 1
