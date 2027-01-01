#!/usr/bin/env bash
# The release test: apps that use only the release bundles, built as a user builds them and run
# in headless Chromium (ci step release-apps). The apps of tests/release/apps are copied to a
# directory of their own with an empty home and Roc cache, and only roc, boink and node on PATH;
# the bundles come from a local server of the release (scripts/release-lib.sh), under their
# release URLs:
#   spa   a hand-written single page app with a component of roc-boink-html-widgets
#   tpl   a single page app with a .boink template
#   counter  examples/counter_l3/app.roc, its header paths made the release URLs
#   ssr   a template page in a package, rendered by a basic-webserver server and hydrated by a
#         client
# All of them name the one web platform, roc-boink-web. spa and tpl are built twice: release
# with boink build (plain roc for an app without templates) into www/APP/, and check with `boink build --check`
# (the check platform of the same bundle) into www/APP-check/, where the page checks.
# Each app's expects run first (`roc test`, with TestHost of roc-boink-core), and before them
# the expects of the released packages.
#
# Usage, after scripts/release.sh: scripts/release-apps.sh [dist_dir]   (default dist/<version of build.zig.zon>)
# ROC and BOINK override tools/roc/roc and zig-out/bin/boink. RELEASE_NO_SEED=1 downloads the
# packages of other projects too, in place of a copy from the user's Roc cache.
#
# A basic-webserver release runs on the Roc nightlies it was built for or checked on. When
# .roc-version is another one, the ssr app is skipped with a warning; with RELEASE_GATE=1 that
# fails. The release and its nightlies are the pin lines of scripts/e2e-deploy.sh. RELEASE_APPS_ROC_VERSION stands in for
# .roc-version (the test of that path).
. "$(dirname "$0")/roc-env.sh"
set -u
cd "$(dirname "$0")/.." || exit 2
root=$(pwd)
dist=$(cd "${1:-dist/$(scripts/zon-version.sh)}" && pwd) || exit 2
roc=${ROC:-tools/roc/roc}
roc=$(cd "$(dirname "$roc")" && pwd)/$(basename "$roc")
boink=${BOINK:-zig-out/bin/boink}
boink=$(cd "$(dirname "$boink")" && pwd)/$(basename "$boink")
export TMPDIR=${TMPDIR:-$root/.tmp/tmp}
mkdir -p "$TMPDIR" .tmp/release-apps
. scripts/release-lib.sh

die() { echo "release-apps: $*" >&2; exit 1; }

pw=$root/tools/playwright/node_modules/.bin
[ -x "$pw/playwright" ] || die "Playwright not found in tools/. Run scripts/fetch-tools.sh (needs npm)."
[ -x "$boink" ] || die "no $boink: run tools/zig/zig build boink"
node=$(command -v node) || die "no node"
webserver=$(sed -n 's/^webserver=//p' scripts/e2e-deploy.sh)
webserver_nightlies=$(sed -n 's/^webserver_nightlies="\(.*\)"$/\1/p' scripts/e2e-deploy.sh)
http=$(grep -o 'https://github.com/roc-lang/http/[^"]*' examples/ssr/server.roc)
[ -n "$webserver" ] && [ -n "$webserver_nightlies" ] && [ -n "$http" ] || die "no basic-webserver pin in scripts/e2e-deploy.sh or http URL in examples/ssr/server.roc"
ours=${RELEASE_APPS_ROC_VERSION:-$(tr -d ' \n' <.roc-version)}
ssr=1
if [[ " $webserver_nightlies " != *" $ours "* ]]; then
  msg="the ssr app did not run: .roc-version is $ours, but basic-webserver ($webserver) runs on $webserver_nightlies only"
  [ "${RELEASE_GATE:-}" != 1 ] || die "$msg (RELEASE_GATE=1)"
  echo "release-apps: WARNING: $msg" >&2
  ssr=0
fi
[ $ssr = 0 ] || echo "release-apps: the ssr server on basic-webserver $webserver, apps by $("$roc" version)"

(cd "$dist" && sha256sum --quiet -c SHA256SUMS) || die "SHA256SUMS of $dist does not match"
work=$(mktemp -d "$root/.tmp/release-apps/run.XXXXXX")
serve_pid= page_pid=
stop() {
  [ -n "$1" ] || return 0
  kill -TERM "$1" 2>/dev/null
  for _ in $(seq 50); do kill -0 "$1" 2>/dev/null || break; sleep 0.1; done
  kill -KILL "$1" 2>/dev/null
  wait "$1" 2>/dev/null
}
trap 'stop "$page_pid"; stop "$serve_pid"; rm -rf "$work"' EXIT
trap 'exit 130' INT TERM

new_home "$work/home"
serve_dir "$dist" "$work" || exit 1
fetch_all "$work/home" "$work" "$dist" || exit 1
mkdir -p "$work/bin" "$work/apps" "$work/www" "$work/tmp"
ln -s "$roc" "$work/bin/roc"
ln -s "$boink" "$work/bin/boink"
ln -s "$node" "$work/bin/node"
cp -r tests/release/apps/. "$work/apps/"

# run CMD...: a command of the user, in $work/apps: only roc, boink and node, the empty home.
run() { (cd "$work/apps" && env -i PATH="$work/bin" HOME="$work/home" TMPDIR="$work/tmp" "$@"); }

# header FILE [PLATFORM]: the URLs of the release into the header of FILE.
header() {
  sed -i -e "s|@CORE@|$(url_of roc-boink-core "$dist")|" -e "s|@HTML@|$(url_of roc-boink-html "$dist")|" -e "s|@UI@|$(url_of roc-boink-html-widgets "$dist")|" \
    -e "s|@WEBSERVER@|$webserver|" -e "s|@HTTP@|$http|" "$work/apps/$1"
  [ $# -lt 2 ] || sed -i "s|platform \"[^\"]*\"|platform \"$(url_of "$2" "$dist")\"|" "$work/apps/$1"
  ! grep -q '"@' "$work/apps/$1" || die "a URL is missing in the header of $1"
}

# expects FILE: `boink test`.
expects() {
  local log
  log=$(run boink test "$1" 2>&1)
  if printf '%s\n' "$log" | grep -qE '^(All \([0-9]+\) tests|1 test) passed' && clean "$log"; then
    echo "ok   boink test $1: $(printf '%s\n' "$log" | grep -oE '^(All \([0-9]+\) tests|1 test) passed')"
  else
    printf '%s\n' "$log" >&2
    die "boink test $1 failed"
  fi
}

# build OUT ARG...: `boink build ARG... --output=OUT` (the release platform; a template app,
# or one whose local package has templates, from its copy in .boink/).
build() {
  local out=$1 log
  shift
  mkdir -p "$(dirname "$out")"
  log=$(run boink build "--output=$out" "$@" 2>&1)
  if [ ! -f "$out" ] || ! clean "$log"; then
    printf '%s\n' "$log" >&2
    die "boink build $* failed"
  fi
  echo "ok   boink build $*: $(wc -c <"$out") B"
}
wasm="--opt=size --target=wasm32 --wasm-stack-size=1048576"

# web APP: APP's release build into www/APP/, its check build (`boink build --check`) into
# www/APP-check/.
web() {
  local log
  [ "$1" = counter ] || expects "$1/app.roc"
  build "$work/www/$1/app.wasm" $wasm "$1/app.roc"
  mkdir -p "$work/www/$1-check"
  log=$(run boink build --check $wasm "--output=$work/www/$1-check/app.wasm" "$1/app.roc" 2>&1)
  if [ ! -f "$work/www/$1-check/app.wasm" ] || ! clean "$log"; then
    printf '%s\n' "$log" >&2
    die "boink build --check $1/app.roc failed"
  fi
  echo "ok   boink build --check $1/app.roc: $(wc -c <"$work/www/$1-check/app.wasm") B"
  cp "$dist/roc-boink-runtime.js" "$work/apps/index.html" "$work/www/$1/"
  cp "$dist/roc-boink-runtime.js" "$work/apps/index.html" "$work/www/$1-check/"
}
for name in roc-boink-core roc-boink-html roc-boink-html-widgets; do
  hash=$(url_of $name "$dist")
  hash=${hash##*-}
  ln -s "$work/home/.cache/roc/packages/${hash%.tar.zst}" "$work/apps/$name"
  expects "$name/main.roc"
done
header spa/app.roc roc-boink-web
web spa
# counter: examples/counter_l3/app.roc as a user copies it, its three header paths made the release
# URLs. docs/DEVELOPING.md calls it the smallest app, so it names only core and html: a path that no
# release holds (a package such as spec) is left in the header and fails here.
mkdir -p "$work/apps/counter"
sed -e 's|^\tpf: platform "[^"]*"|\tpf: platform "@PLATFORM@"|' -e 's|^\tcore: "[^"]*"|\tcore: "@CORE@"|' -e 's|^\thtml: "[^"]*"|\thtml: "@HTML@"|' examples/counter_l3/app.roc >"$work/apps/counter/app.roc"
header counter/app.roc roc-boink-web
! grep -qE '^	[a-z_]+: (platform )?"\.' "$work/apps/counter/app.roc" || die "examples/counter_l3/app.roc names a package by a path: $(grep -E '^	[a-z_]+: (platform )?"\.' "$work/apps/counter/app.roc" | tr -d '\t')"
web counter
header tpl/app.roc roc-boink-web
web tpl
if [ $ssr = 1 ]; then
  header ssr/lib/main.roc
  header ssr/client/app.roc roc-boink-web
  header ssr/server/main.roc
  expects ssr/server/main.roc
  build "$work/www/ssr/app.wasm" $wasm ssr/client/app.roc
  build "$work/server" --opt=speed ssr/server/main.roc
  cp "$dist/roc-boink-runtime.js" "$work/apps/ssr/client/boot.js" "$work/www/ssr/"
fi

# The browser test is a tool of this repository: it builds with the user's Roc cache.
log=$(roc_again build $ROC_LOWER --output="$work/apps_test" tests/release/apps_test.roc 2>&1)
[ -x "$work/apps_test" ] || { printf '%s\n' "$log" >&2; die "tests/release/apps_test.roc did not build"; }
export PATH="$pw:$PATH" PLAYWRIGHT_BROWSERS_PATH="$root/tools/ms-playwright"

# up URL: wait until the page server answers.
up() {
  for _ in $(seq 100); do
    curl -sf -o /dev/null "$1" && return 0
    kill -0 "$page_pid" 2>/dev/null || break
    sleep 0.1
  done
  cat "$work/page.log" >&2
  die "no answer at $1"
}
page() { RELEASE_PAGE=$1 RELEASE_URL=$2 timeout 60 "$work/apps_test" || die "$1 at $2 failed"; }

port=$(scripts/free-port.sh 1 auto) || exit 1
PATH=$work/bin "$node" "$work/apps/serve.mjs" "$work/www" "$port" >"$work/page.log" 2>&1 &
page_pid=$!
up "http://127.0.0.1:$port/spa/"
page spa "http://127.0.0.1:$port/spa/"
page spa "http://127.0.0.1:$port/spa-check/"
page tpl "http://127.0.0.1:$port/tpl/"
page tpl "http://127.0.0.1:$port/tpl-check/"
page counter "http://127.0.0.1:$port/counter/"
page counter "http://127.0.0.1:$port/counter-check/"
stop "$page_pid"
page_pid=
if [ $ssr = 1 ]; then
  port=$(scripts/free-port.sh 1 auto) || exit 1
  env -i PORT="$port" BOINK_WWW="$work/www/ssr" TMPDIR="$work/tmp" "$work/server" >"$work/page.log" 2>&1 &
  page_pid=$!
  up "http://127.0.0.1:$port/plum/fig"
  page ssr "http://127.0.0.1:$port/plum/fig"
  stop "$page_pid"
  page_pid=
fi
[ $ssr = 1 ] && echo "release-apps: ok" || echo "release-apps: ok (ssr skipped)"
