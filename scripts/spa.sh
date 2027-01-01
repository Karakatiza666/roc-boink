#!/usr/bin/env bash
# The served SPA example (examples/spa, docs/BOINK_CONSOLIDATE.md DP3): a routed web client
# (app.roc, routes/), built by `boink build` into a site (dist/: index.html, _boink/ with the
# hashed runtime, wasm and add-ons and the stable boot.js, 404.html), and a basic-webserver
# server (server/) that serves the site: `_boink/` as static files (the hashed names
# immutable), the page from dist/index.html at every path with no file extension, with no
# server render.
#
# Usage, from anywhere (paths are from the repo root):
#   scripts/spa.sh check                  boink check and boink test of the client, roc check and
#                                         roc test of the server (no wasm, no server build)
#   scripts/spa.sh build [release]        the release site of the client (`boink build`, then a
#                                         copy of examples/spa/dist) into build/spa/release/dist/,
#                                         and the server into build/spa/server
#   scripts/spa.sh serve release <port>   run build/spa/server on 127.0.0.1:<port> (HOST
#                                         overrides) with BOINK_WWW=build/spa/release/dist
#
# The one flavor is `release` (no render law, `check: false` in boot.js); the word is there so
# scripts/e2e-deploy.sh drives this script as it drives scripts/ssr.sh. `build` needs zig (it
# runs `zig build host boink`, which makes the web platform flavors). ROC overrides tools/roc/roc.
. "$(dirname "$0")/roc-env.sh"
set -u
root=$(cd "$(dirname "$0")/.." && pwd)
cd "$root" || exit 2
roc=${ROC:-$root/tools/roc/roc}
boink=${BOINK:-$root/zig-out/bin/boink}
ex=examples/spa
out=build/spa
export TMPDIR=${TMPDIR:-$root/.tmp/tmp}
mkdir -p "$TMPDIR"

die() { echo "spa.sh: $*" >&2; exit 1; }

# roc exits 1 on an error but still writes the output, and 2 when it only warns. A warning in a
# downloaded release (roc/packages/<hash>/) is not ours and does not fail the step.
ours_clean() {
  local all upstream
  all=$(printf '%s\n' "$1" | grep -c '^── ● ')
  upstream=$(printf '%s\n' "$1" | grep -cE '^── ● .*roc/packages/[A-Za-z0-9]+/')
  [ "$all" -eq "$upstream" ] && ! printf '%s\n' "$1" | grep -q '^── ✗ '
}

# build_clean OUTPUT: boink's output has no error and no warning but the allowed ones: `dbg` in an
# optimized build, and a warning of a downloaded release (roc/packages/<hash>/).
build_clean() {
  local all allowed
  all=$(printf '%s\n' "$1" | grep -c '^── ● ')
  allowed=$(printf '%s\n' "$1" | grep -cE '^── ● .*roc/packages/[A-Za-z0-9]+/')
  allowed=$((allowed + $(printf '%s\n' "$1" | grep -ci 'in optimized build')))
  [ "$all" -le "$allowed" ] && ! printf '%s\n' "$1" | grep -q '^── ✗ '
}

check() {
  [ -x "$boink" ] || die "no $boink: run tools/zig/zig build boink"
  local f o fail=0 tool
  for f in "$ex/app.roc" "$ex/server/main.roc"; do
    # The client has templates (routes/): boink compiles them into its copy; the server is plain Roc.
    if [ "$f" = "$ex/app.roc" ]; then tool=("$boink" check --roc="$roc"); else tool=("$roc" check); fi
    o=$("${tool[@]}" $ROC_LOWER "$f" 2>&1)
    if printf '%s\n' "$o" | grep -q '^No errors found' || { printf '%s\n' "$o" | grep -qE '^── 0 errors? and' && ours_clean "$o"; }; then
      echo "ok   check $f"
    else
      printf '%s\n' "$o" >&2; echo "FAIL check $f" >&2; fail=1
    fi
    if [ "$f" = "$ex/app.roc" ]; then tool=("$boink" test --no-specs --roc="$roc"); else tool=("$roc" test); fi
    o=$("${tool[@]}" $ROC_LOWER "$f" 2>&1)
    if printf '%s\n' "$o" | grep -qE '^(All \([0-9]+\) tests|1 test) passed' && ours_clean "$o"; then
      echo "ok   test $f: $(printf '%s\n' "$o" | grep -oE '^(All \([0-9]+\) tests|1 test) passed')"
    else
      printf '%s\n' "$o" >&2; echo "FAIL test $f" >&2; fail=1
    fi
  done
  return $fail
}

build() {
  [ "${1:-release}" = release ] || die "unknown flavor $1 (the one flavor is release)"
  "$root/tools/zig/zig" build host boink || die "zig build host boink failed"
  local dist=$out/release/dist o file rc
  file=$("$boink" flavor --pick --platform=web --axes=release) || die "boink flavor --pick failed"
  [ -f "platforms/web/$file" ] || die "platforms/web/$file is missing: run zig build first"
  # The site of the app (RT16): examples/spa/dist/, in the release flavor of the platform.
  rm -rf "$ex/dist"
  # The app first: boink takes the first .roc argument as the app, and --replace-dep names one.
  o=$("$boink" build --roc="$roc" $ROC_LOWER --opt=size --no-cache "$ex/app.roc" --replace-dep ./platforms/web/main.roc "./platforms/web/$file" 2>&1)
  rc=$?
  # roc exits 2 when it only warns (`dbg` in an optimized build, or a warning of a downloaded release).
  if { [ $rc -ne 0 ] && [ $rc -ne 2 ]; } || [ ! -f "$ex/dist/index.html" ] || ! build_clean "$o"; then
    printf '%s\n' "$o" >&2; die "client build failed"
  fi
  rm -rf "$out/release"
  mkdir -p "$out/release"
  cp -r "$ex/dist" "$dist"
  rm -f "$out/server"
  o=$("$roc" build $ROC_LOWER --opt=speed --output="$out/server" "$ex/server/main.roc" 2>&1)
  if [ ! -x "$out/server" ] || ! ours_clean "$o"; then
    printf '%s\n' "$o" >&2; die "server build failed"
  fi
  echo "built $dist ($(cat "$dist"/_boink/app.*.wasm | wc -c) B wasm) and $out/server"
}

serve() {
  local flavor=${1:-} port=${2:-}
  [ "$flavor" = release ] && [ -n "$port" ] || die "usage: scripts/spa.sh serve release <port>"
  [ -x "$out/server" ] && [ -f "$out/release/dist/index.html" ] || die "run scripts/spa.sh build first"
  BOINK_WWW=$root/$out/release/dist PORT=$port HOST=${HOST:-127.0.0.1} exec "$out/server"
}

case ${1:-} in
check) check ;;
build) build "${2:-release}" ;;
serve) serve "${2:-}" "${3:-}" ;;
*) sed -n '2,18p' "$0" | sed 's/^# \{0,1\}//' >&2; exit 2 ;;
esac
