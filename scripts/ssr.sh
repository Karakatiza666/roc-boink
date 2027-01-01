#!/usr/bin/env bash
# The SSR example (examples/ssr, docs/BOINK_CONSOLIDATE.md DP1): a routed app (routes/, the pages
# and the layout), a web client (app.roc) and a basic-webserver server (server.roc) that render the
# same Routes, with the status, the redirect and the title of the request.
#
# Usage, from anywhere (paths are from the repo root):
#   scripts/ssr.sh check                    boink check and boink test of the client and
#                                           the server (no wasm, no server build)
#   scripts/ssr.sh build [check|release]    the site of the client (`boink build`: dist/ with
#                                           index.html and _boink/, the hashed runtime, wasm and
#                                           add-ons and the stable boot.js) of the flavor, copied to
#                                           build/ssr/<flavor>/dist/, and the server into
#                                           build/ssr/server (one binary for both flavors;
#                                           default flavor: check)
#   scripts/ssr.sh serve <flavor> <port>    run build/ssr/server on 127.0.0.1:<port> (HOST
#                                           overrides) with BOINK_WWW=build/ssr/<flavor>/dist
#
# The check flavor is the client on the check host with the template's op list (`ops`), the
# render law, `check: true` in the boot (`boink build --check`), and the test hook
# client/check-hook.js (it records the server's nodes; the script adds it to the copy's
# index.html and _boink/); the release flavor is `release` (the client gives `ops`), the
# site as a user deploys it. The server reads dist/index.html at start and splices the render
# into it (Shell.page). `build` needs zig (it runs `zig build host boink`, which also makes the
# web platform flavors). ROC overrides tools/roc/roc.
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

# boink compiles lib/'s templates into each app's copy (.boink/<app>/_pkg/site/) and builds the app from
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
    o=$("$boink" test --no-specs --roc="$roc" $ROC_LOWER "$f" 2>&1)
    if printf '%s\n' "$o" | grep -qE '^(All \([0-9]+\) tests|1 test) passed' && ours_clean "$o"; then
      echo "ok   boink test $f: $(printf '%s\n' "$o" | grep -oE '^(All \([0-9]+\) tests|1 test) passed')"
    else
      printf '%s\n' "$o" >&2; echo "FAIL boink test $f" >&2; fail=1
    fi
  done
  return $fail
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

build() {
  local flavor=${1:-check} flags file o rc
  case $flavor in
  check) flags=(--check) ;;
  release) flags=() ;;
  *) die "unknown flavor $flavor (check or release)" ;;
  esac
  "$root/tools/zig/zig" build host boink || die "zig build host boink failed"
  local dist=$out/$flavor/dist
  # The release flavor is the platform's release file (boink's flavor table); the check flavor is
  # the check platform the app's header names.
  if [ "$flavor" = release ]; then
    file=$("$boink" flavor --pick --platform=web --axes=release) || die "boink flavor --pick failed"
    [ -f "platforms/web/$file" ] || die "platforms/web/$file is missing: run zig build first"
    flags=(--replace-dep ./platforms/web/main.roc "./platforms/web/$file")
  fi
  # The site (RT16): examples/ssr/dist/.
  rm -rf "$ex/dist"
  # The app first: boink takes the first .roc argument as the app, and --replace-dep names one.
  o=$("$boink" build --roc="$roc" $ROC_LOWER --opt=size --no-cache "$ex/app.roc" "${flags[@]}" 2>&1)
  rc=$?
  # roc exits 2 when it only warns (`dbg` in an optimized build, or a warning of a downloaded release).
  if { [ $rc -ne 0 ] && [ $rc -ne 2 ]; } || [ ! -f "$ex/dist/index.html" ] || ! build_clean "$o"; then
    printf '%s\n' "$o" >&2; die "client build ($flavor) failed"
  fi
  rm -rf "$out/$flavor"
  mkdir -p "$out/$flavor"
  cp -r "$ex/dist" "$dist"
  # The check flavor's test hook, before the boot's script tag (module scripts run in order).
  if [ "$flavor" = check ]; then
    cp "$ex/client/check-hook.js" platforms/web/www/check-repairs.js "$dist/_boink/"
    local tag='<script type="module" src="/_boink/boot.js"></script>'
    grep -qF "$tag" "$dist/index.html" || die "the shell has no boot script tag: $tag"
    node -e 'const fs = require("fs"); const [f, tag] = process.argv.slice(1); fs.writeFileSync(f, fs.readFileSync(f, "utf8").replace(tag, "<script type=\"module\" src=\"/_boink/check-hook.js\"></script>\n" + tag))' "$dist/index.html" "$tag" || die "the test hook was not added"
  fi
  # One server binary for both flavors: it serves whichever dist/ BOINK_WWW names.
  rm -f "$out/server"
  o=$("$boink" build --roc="$roc" $ROC_LOWER --opt=speed --output="$out/server" "$ex/server.roc" 2>&1)
  if [ ! -x "$out/server" ] || ! ours_clean "$o"; then
    printf '%s\n' "$o" >&2; die "server build failed"
  fi
  echo "built $dist ($(cat "$dist"/_boink/app.*.wasm | wc -c) B wasm) and $out/server"
}

serve() {
  local flavor=${1:-} port=${2:-}
  [ -n "$flavor" ] && [ -n "$port" ] || die "usage: scripts/ssr.sh serve <check|release> <port>"
  [ -x "$out/server" ] && [ -f "$out/$flavor/dist/index.html" ] || die "run scripts/ssr.sh build $flavor first"
  BOINK_WWW=$root/$out/$flavor/dist PORT=$port HOST=${HOST:-127.0.0.1} exec "$out/server"
}

case ${1:-} in
check) check ;;
build) build "${2:-check}" ;;
serve) serve "${2:-}" "${3:-}" ;;
*) sed -n '2,19p' "$0" | sed 's/^# \{0,1\}//' >&2; exit 2 ;;
esac
