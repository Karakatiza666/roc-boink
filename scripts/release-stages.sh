#!/usr/bin/env bash
# The stages of the one web URL (FL1 F6), run by scripts/release.sh: apps that name the
# release's roc-boink-web by URL, built as a user builds them (only roc and boink on PATH, an
# empty home and Roc cache, the bundles from a local server of the release):
#   release  plain `roc build`: the bundle's root, the release platform
#   check    `boink build --check`: boink downloads the bundle (`roc deps`) and builds on
#            check/main.roc of roc's package cache (zig/boink/src/stage.zig)
#   dev      `boink build --dev-keep --opt=dev`, the build of `boink dev`: dev/ for a template
#            app, check/ for another
# Each wasm must be byte-identical to the build of the same app on the platform's path in this
# tree: release and check by scripts/roc-build-app.sh (`release`, no word), dev by the same
# boink line. The app names the web bundle by the local server's URL, so boink's own download
# runs; core, html and ui are fetched first by their release URLs (scripts/release-lib.sh).
# The apps: tests/release/apps/spa (hand-written, with the components) and examples/todomvc_tpl
# (templates).
#
# Usage: scripts/release-stages.sh DIST WORK   (ROC and BOINK override tools/roc/roc and
# zig-out/bin/boink; WORK is replaced and must be in this tree, for the relative paths of the
# path builds). WORK/stages.tsv: one row per build, `app stage url-sha256 path-sha256 bytes
# verdict`.
. "$(dirname "$0")/roc-env.sh"
set -uo pipefail
cd "$(dirname "$0")/.." || exit 2
root=$(pwd)
dist=$(cd "${1:?DIST}" && pwd) || exit 2
work=${2:?WORK}
roc=${ROC:-tools/roc/roc}
roc=$(cd "$(dirname "$roc")" && pwd)/$(basename "$roc")
boink=${BOINK:-zig-out/bin/boink}
boink=$(cd "$(dirname "$boink")" && pwd)/$(basename "$boink")
export TMPDIR=${TMPDIR:-$root/.tmp/tmp}
. scripts/release-lib.sh

die() { echo "release-stages: $*" >&2; exit 1; }

rm -rf "$work"
mkdir -p "$work/bin" "$work/tmp" "$work/url" "$work/path" "$work/out"
work=$(cd "$work" && pwd)
case $work in "$root"/*) ;; *) die "$work is not in $root" ;; esac
ln -s "$roc" "$work/bin/roc"
ln -s "$boink" "$work/bin/boink"
serve_pid=
trap '[ -z "$serve_pid" ] || kill "$serve_pid" 2>/dev/null' EXIT
new_home "$work/home"
serve_dir "$dist" "$work" || exit 1
for name in roc-boink-core roc-boink-html roc-boink-html-widgets; do
  f=$(url_of $name "$dist") || die "no $name in $dist/urls.txt"
  fetch "$work/home" "$work" "${f##*/}" package || exit 1
done
web=$(url_of roc-boink-web "$dist") || die "no roc-boink-web in $dist/urls.txt"
local_web="http://127.0.0.1:$serve_port/${web##*/}"
hash=${web##*-}
[ ! -e "$work/home/.cache/roc/packages/${hash%.tar.zst}" ] || die "the web bundle is in the new cache before boink runs"

# header FILE ALIAS=VALUE...: the dependency ALIAS of the app header gets VALUE.
header() {
  python3 -I - "$@" <<'PY' || die "the header of $1"
import re, sys
path, *pairs = sys.argv[1:]
s = open(path).read()
for pair in pairs:
    k, v = pair.split("=", 1)
    s, n = re.subn(r'^(\t%s: (?:platform )?)"[^"]*"' % re.escape(k), lambda m: m.group(1) + '"' + v + '"', s, count=1, flags=re.M)
    if n != 1:
        sys.exit(f"{path}: no `{k}:` line")
open(path, "w").write(s)
PY
}
rel() { python3 -I -c 'import os, sys; print(os.path.relpath(sys.argv[1], sys.argv[2]))' "$1" "$2"; }

# user DIR CMD...: a command of the user in DIR: only roc and boink, the new home.
user() { (cd "$1" && shift && env -i PATH="$work/bin" HOME="$work/home" TMPDIR="$work/tmp" "$@"); }

wasm=(--target=wasm32 --wasm-stack-size=1048576 --no-cache)
tsv=$work/stages.tsv
: >"$tsv"
fails=0
# same APP STAGE URL_WASM PATH_WASM LOG...: compare, and record the row.
same() {
  local app=$1 st=$2 u=$3 p=$4 us=- ps=- bytes=- verdict
  shift 4
  [ -f "$u" ] && us=$(sha256sum <"$u" | cut -c1-64) && bytes=$(wc -c <"$u")
  [ -f "$p" ] && ps=$(sha256sum <"$p" | cut -c1-64)
  if [ "$us" != - ] && [ "$us" = "$ps" ]; then verdict=same; else verdict=FAIL; fi
  printf '%s\t%s\t%s\t%s\t%s\t%s\n' "$app" "$st" "$us" "$ps" "$bytes" "$verdict" >>"$tsv"
  if [ $verdict = same ]; then
    echo "ok   $app $st: the URL build is the path build ($bytes B)" >&2
  else
    fails=$((fails + 1))
    echo "FAIL $app $st: the URL build ($us) is not the path build ($ps)" >&2
    local f
    for f in "$@"; do [ ! -s "$f" ] || { echo "--- $f" >&2; tail -n 40 "$f" >&2; }; done
  fi
}

for src in tests/release/apps/spa examples/todomvc_tpl; do
  app=$(basename "$src")
  u=$work/url/$app r=$work/url/$app-release p=$work/path/$app o=$work/out/$app
  for d in "$u" "$r" "$p"; do mkdir -p "$d" && cp -r "$src/." "$d/" && rm -rf "$d/.boink"; done
  for d in "$u" "$r"; do
    header "$d/app.roc" "pf=$local_web" "core=$(url_of roc-boink-core "$dist")" "html=$(url_of roc-boink-html "$dist")"
    ! grep -q '^	ui: ' "$d/app.roc" || header "$d/app.roc" "ui=$(url_of roc-boink-html-widgets "$dist")"
  done
  header "$p/app.roc" "pf=$(rel "$root/platforms/web/main.roc" "$p")" "core=$(rel "$root/packages/core/main.roc" "$p")" "html=$(rel "$root/packages/html/main.roc" "$p")"
  ! grep -q '^	ui: ' "$p/app.roc" || header "$p/app.roc" "ui=$(rel "$root/packages/ui/main.roc" "$p")"
  mkdir -p "$o"
  # check first: boink downloads the web bundle.
  user "$u" boink build --check --opt=size "${wasm[@]}" --output="$o/url-check.wasm" app.roc >"$o/url-check.log" 2>&1
  [ -d "$work/home/.cache/roc/packages/${hash%.tar.zst}/check" ] || echo "FAIL $app: boink did not download the web bundle into the new cache" >&2
  scripts/roc-build-app.sh "$roc" size "$p/app.roc" "$o/path-check.wasm" >"$o/path-check.log" 2>&1
  same "$app" check "$o/url-check.wasm" "$o/path-check.wasm" "$o/url-check.log" "$o/path-check.log"
  # release: a template app runs `boink gen` first, then plain roc.
  if compgen -G "$r/*.boink" >/dev/null; then user "$r" boink gen . >"$o/url-release.log" 2>&1; fi
  user "$r" roc build $ROC_LOWER --opt=size "${wasm[@]}" --output="$o/url-release.wasm" app.roc >>"$o/url-release.log" 2>&1
  scripts/roc-build-app.sh "$roc" size "$p/app.roc" "$o/path-release.wasm" release >"$o/path-release.log" 2>&1
  same "$app" release "$o/url-release.wasm" "$o/path-release.wasm" "$o/url-release.log" "$o/path-release.log"
  user "$u" boink build --dev-keep --opt=dev "${wasm[@]}" --output="$o/url-dev.wasm" app.roc >"$o/url-dev.log" 2>&1
  (cd "$p" && "$boink" build --roc="$roc" --dev-keep --opt=dev "${wasm[@]}" --output="$o/path-dev.wasm" app.roc) >"$o/path-dev.log" 2>&1
  same "$app" dev "$o/url-dev.wasm" "$o/path-dev.wasm" "$o/url-dev.log" "$o/path-dev.log"
  # Three platforms: the check and dev builds are not the release build.
  if cmp -s "$o/url-check.wasm" "$o/url-release.wasm" || cmp -s "$o/url-dev.wasm" "$o/url-release.wasm"; then
    fails=$((fails + 1))
    printf '%s\tstages\t-\t-\t-\tFAIL\n' "$app" >>"$tsv"
    echo "FAIL $app: a check or dev build is the release build" >&2
  fi
done
cat "$tsv"
[ $fails = 0 ] || die "$fails of the stage builds failed (rows in $tsv)"
echo "release-stages: ok" >&2
