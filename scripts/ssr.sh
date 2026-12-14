#!/usr/bin/env bash
# The SSR example (examples/ssr, docs/BOINK_CONSOLIDATE.md DP1): a routed app (routes/, the pages
# and the layout), a web client (app.roc) and a basic-webserver server (server.roc) that render the
# same Routes, with the status, the redirect and the title of the request.
#
# Usage, from anywhere (paths are from the repo root):
#   scripts/ssr.sh check                    boink check and boink test of the client and
#                                           the server (no wasm, no server build)
#   scripts/ssr.sh build [check|release]    the client wasm of the flavor, runtime.js and the
#                                           flavor's boot.js into build/ssr/<flavor>/www/, and the
#                                           server into build/ssr/server (one binary for both
#                                           flavors; default flavor: check)
#   scripts/ssr.sh serve <flavor> <port>    run build/ssr/server on 127.0.0.1:<port> (HOST
#                                           overrides) with BOINK_WWW=build/ssr/<flavor>/www
#
# The check flavor is the client on the check host with the template's op list (`ops`), the
# render law, and boot-check.js (check: true and the test hook that records the server's
# nodes); the release flavor is `release` (the client gives `ops`) with boot.js and runtime.js without its comments
# (scripts/strip-js-comments.mjs; the check flavor's runtime.js is the source). `build` needs zig (it runs
# `zig build host boink`, which also makes the web platform flavors). ROC overrides tools/roc/roc.
. "$(dirname "$0")/roc-env.sh"
set -u
root=$(cd "$(dirname "$0")/.." && pwd)
cd "$root" || exit 2
roc=${ROC:-$root/tools/roc/roc}
boink=${BOINK:-$root/zig-out/bin/boink}
ex=examples/ssr
out=build/ssr
export TMPDIR=${TMPDIR:-$root/.tmp/tmp}
mkdir -p "$TMPDIR"

die() { echo "ssr.sh: $*" >&2; exit 1; }

# roc exits 1 on an error but still writes the output, and 2 when it only warns. A warning in a
# downloaded release (roc/packages/<hash>/) is not ours and does not fail the step.
ours_clean() {
  local all upstream
  all=$(printf '%s\n' "$1" | grep -c '^── ● ')
  upstream=$(printf '%s\n' "$1" | grep -cE '^── ● .*roc/packages/[A-Za-z0-9]+/')
  [ "$all" -eq "$upstream" ] && ! printf '%s\n' "$1" | grep -q '^── ✗ '
}

# boink compiles lib/'s templates into each app's copy (.boink/<app>/pkg/site/) and builds the app from
# a copy whose header names it, so lib, client and server go through boink.
need_boink() {
  [ -x "$boink" ] || die "no $boink: run tools/zig/zig build boink"
}

check() {
  need_boink
  local f o fail=0
  for f in "$ex/app.roc" "$ex/server.roc"; do
    o=$("$boink" check --roc="$roc" $ROC_LOWER "$f" 2>&1)
    if printf '%s\n' "$o" | grep -q '^No errors found' || { printf '%s\n' "$o" | grep -qE '^── 0 errors? and' && ours_clean "$o"; }; then
      echo "ok   boink check $f"
    else
      printf '%s\n' "$o" >&2; echo "FAIL boink check $f" >&2; fail=1
    fi
    o=$("$boink" test --roc="$roc" $ROC_LOWER "$f" 2>&1)
    if printf '%s\n' "$o" | grep -qE '^All \([0-9]+\) tests passed' && ours_clean "$o"; then
      echo "ok   boink test $f: $(printf '%s\n' "$o" | grep -oE '^All \([0-9]+\) tests passed')"
    else
      printf '%s\n' "$o" >&2; echo "FAIL boink test $f" >&2; fail=1
    fi
  done
  return $fail
}

build() {
  local flavor=${1:-check} word boot
  case $flavor in
  check) word= boot=boot-check.js ;;
  release) word=release boot=boot.js ;;
  *) die "unknown flavor $flavor (check or release)" ;;
  esac
  "$root/tools/zig/zig" build host boink || die "zig build host boink failed"
  local www=$out/$flavor/www
  rm -rf "$www"
  mkdir -p "$www"
  scripts/roc-build-app.sh "$roc" size "$ex/app.roc" "$www/app.wasm" $word || die "client build ($flavor) failed"
  # The release runtime.js has no comments (SJ1, scripts/strip-js-comments.mjs); check keeps them.
  # router.js is the router's add-on (RT4), which boot.js loads: the routed page links and Back.
  if [ "$flavor" = release ]; then
    node scripts/strip-js-comments.mjs platforms/web/www/runtime.js "$www/runtime.js" || die "the comments of runtime.js were not stripped"
    node scripts/strip-js-comments.mjs platforms/web/www/router.js "$www/router.js" || die "the comments of router.js were not stripped"
  else
    cp platforms/web/www/runtime.js platforms/web/www/router.js "$www/"
  fi
  cp "$ex/client/$boot" "$www/boot.js"
  # The check flavor's lines of hydration's repairs, which boot-check.js imports (JF3 M7).
  if [ "$flavor" = check ]; then cp platforms/web/www/check-repairs.js "$www/check-repairs.js"; fi
  # One server binary for both flavors: it serves whichever www/ BOINK_WWW names.
  local o
  rm -f "$out/server"
  o=$("$boink" build --roc="$roc" $ROC_LOWER --opt=speed --output="$out/server" "$ex/server.roc" 2>&1)
  if [ ! -x "$out/server" ] || ! ours_clean "$o"; then
    printf '%s\n' "$o" >&2; die "server build failed"
  fi
  echo "built $www (app.wasm $(wc -c <"$www/app.wasm") B) and $out/server"
}

serve() {
  local flavor=${1:-} port=${2:-}
  [ -n "$flavor" ] && [ -n "$port" ] || die "usage: scripts/ssr.sh serve <check|release> <port>"
  [ -x "$out/server" ] && [ -f "$out/$flavor/www/app.wasm" ] || die "run scripts/ssr.sh build $flavor first"
  BOINK_WWW=$root/$out/$flavor/www PORT=$port HOST=${HOST:-127.0.0.1} exec "$out/server"
}

case ${1:-} in
check) check ;;
build) build "${2:-check}" ;;
serve) serve "${2:-}" "${3:-}" ;;
*) sed -n '2,19p' "$0" | sed 's/^# \{0,1\}//' >&2; exit 2 ;;
esac
