#!/usr/bin/env bash
# The served SPA example (examples/spa, docs/BOINK_CONSOLIDATE.md DP3): a web client
# (client/app.roc) built in the release flavor, its static page (www/index.html, www/boot.js)
# and a basic-webserver server (server/) that serves them, with no server render.
#
# Usage, from anywhere (paths are from the repo root):
#   scripts/spa.sh check                  roc check and roc test of the client and the server
#                                         (no wasm, no server build)
#   scripts/spa.sh build [release]        the release client wasm, runtime.js (without its
#                                         comments, scripts/strip-js-comments.mjs), index.html and
#                                         boot.js into build/spa/release/www/, and the server
#                                         into build/spa/server
#   scripts/spa.sh serve release <port>   run build/spa/server on 127.0.0.1:<port> (HOST
#                                         overrides) with BOINK_WWW=build/spa/release/www
#
# The one flavor is `release` (no render law, `check: false` in boot.js); the word is there so
# scripts/e2e-deploy.sh drives this script as it drives scripts/ssr.sh. `build` needs zig (it
# runs `zig build host boink`, which makes the web platform flavors). ROC overrides tools/roc/roc.
. "$(dirname "$0")/roc-env.sh"
set -u
root=$(cd "$(dirname "$0")/.." && pwd)
cd "$root" || exit 2
roc=${ROC:-$root/tools/roc/roc}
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

check() {
  local f o fail=0
  for f in "$ex/client/app.roc" "$ex/server/main.roc"; do
    o=$("$roc" check $ROC_LOWER "$f" 2>&1)
    if printf '%s\n' "$o" | grep -q '^No errors found' || { printf '%s\n' "$o" | grep -qE '^── 0 errors? and' && ours_clean "$o"; }; then
      echo "ok   roc check $f"
    else
      printf '%s\n' "$o" >&2; echo "FAIL roc check $f" >&2; fail=1
    fi
    o=$("$roc" test $ROC_LOWER "$f" 2>&1)
    if printf '%s\n' "$o" | grep -qE '^All \([0-9]+\) tests passed' && ours_clean "$o"; then
      echo "ok   roc test $f: $(printf '%s\n' "$o" | grep -oE '^All \([0-9]+\) tests passed')"
    else
      printf '%s\n' "$o" >&2; echo "FAIL roc test $f" >&2; fail=1
    fi
  done
  return $fail
}

build() {
  [ "${1:-release}" = release ] || die "unknown flavor $1 (the one flavor is release)"
  "$root/tools/zig/zig" build host boink || die "zig build host boink failed"
  local www=$out/release/www o
  rm -rf "$www"
  mkdir -p "$www"
  scripts/roc-build-app.sh "$roc" size "$ex/client/app.roc" "$www/app.wasm" release || die "client build failed"
  # The release runtime.js: without its comments (SJ1, scripts/strip-js-comments.mjs).
  node scripts/strip-js-comments.mjs platforms/web/www/runtime.js "$www/runtime.js" || die "the comments of runtime.js were not stripped"
  cp "$ex/www/index.html" "$ex/www/boot.js" "$www/"
  rm -f "$out/server"
  o=$("$roc" build $ROC_LOWER --opt=speed --output="$out/server" "$ex/server/main.roc" 2>&1)
  if [ ! -x "$out/server" ] || ! ours_clean "$o"; then
    printf '%s\n' "$o" >&2; die "server build failed"
  fi
  echo "built $www (app.wasm $(wc -c <"$www/app.wasm") B) and $out/server"
}

serve() {
  local flavor=${1:-} port=${2:-}
  [ "$flavor" = release ] && [ -n "$port" ] || die "usage: scripts/spa.sh serve release <port>"
  [ -x "$out/server" ] && [ -f "$out/release/www/app.wasm" ] || die "run scripts/spa.sh build first"
  BOINK_WWW=$root/$out/release/www PORT=$port HOST=${HOST:-127.0.0.1} exec "$out/server"
}

case ${1:-} in
check) check ;;
build) build "${2:-release}" ;;
serve) serve "${2:-}" "${3:-}" ;;
*) sed -n '2,18p' "$0" | sed 's/^# \{0,1\}//' >&2; exit 2 ;;
esac
