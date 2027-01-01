#!/usr/bin/env bash
# The stages of the one web URL (FL1 F6), run by scripts/release.sh: apps that name the
# release's roc-boink-web by URL, built as a user builds them (only roc and boink on PATH, an
# empty home and Roc cache, the bundles from a local server of the release):
#   release  plain `roc build`: the bundle's root, the release platform
#   check    `boink build --check`: boink downloads the bundle (`roc deps`) and builds on
#            check/main.roc of roc's package cache (zig/boink/src/stage.zig)
#   dev      `boink build --dev-keep --opt=dev`, the build of `boink dev`: dev/ for a template
#            app, check/ for another
#   site     `boink build` with no --output (RT16): the site, dist/, of the release build
# What must hold (each a FAIL row otherwise):
#   bundle   www/ and dev/www/ of the web bundle have each script of platforms/web/www, but not those of tests
#   site     the listing of dist/: index.html, 404.html, the host files and _boink/ with the boot
#            (boot.js) and the release's files under hashed names, which are the first 8 hex of
#            the SHA-256 of the release assets (roc-boink-runtime.js, roc-boink-router.js,
#            roc-boink-pointer.js, roc-boink-stream.js, roc-boink-locks.js, roc-boink-observe.js; not roc-boink-gpu.js,
#            roc-boink-game.js, roc-boink-send.js, roc-boink-render.js, roc-boink-controls.js, roc-boink-devices.js,
#            roc-boink-assets.js, roc-boink-pictures.js, roc-boink-packs.js, roc-boink-blocks.js, roc-boink-text.js, roc-boink-audio.js, roc-boink-saves.js,
#            roc-boink-tape.js, roc-boink-jobs.js, roc-boink-effects.js, roc-boink-media.js and roc-boink-paste.js, which only an app that uses the module of core gets)
#            and of the release wasm of the same app; no file of the site
#            is boink's own bookkeeping (the manifest is in .boink/)
#   release  the production wasm, against the build of the same app on the platform's path in
#            this tree (scripts/roc-build-app.sh `release`): the same size, the same sections
#            (ids and sizes), and byte-equal data, import, export, memory, global and custom
#            sections; and the size of perf/sizes.tsv's record of the app, where it has one.
#            Byte identity is reported, not required: roc orders the functions of a URL
#            package by the URL's text (spa's release build is fbddf2f5... with the 0.0.1
#            release URL and with http://127.0.0.1:45073/, e155d6be... with
#            http://127.0.0.1:1234/ and on the path), so only the function order may differ
#   check    the staged build equals the reference, the same boink line with the replacement
#            given explicitly (`--replace-dep <URL> <roc cache>/<hash>/check/main.roc`, which
#            turns boink's own pick off); it is not the release build; it exports `debug_on`,
#            which only the check and dev platforms export (the release flavor drops it)
#   dev      the same against `dev/main.roc` (a template app) or `check/main.roc` (another);
#            not the release build; a template app's dev build exports `dev_specs` (the dev
#            platform only), another app's `debug_on`
# The check and dev builds are also compared with the path builds (roc-build-app.sh with no
# word, and boink's dev line on the path app), but only reported: roc orders the functions of
# a path package by its path text, so the same app gives one of two wasm files depending on
# the depth of its directory (spa's check build: fb543325... at depths 1, 2, 4 and 5 below
# .tmp/f6, 62e4d6e4... at depth 3, same size), while a URL package is ordered by its URL text
# and gives one file wherever the home is.
# The apps name every bundle by its release URL, as a user's apps do; the bundles are fetched
# into the new cache by hash from a local server (scripts/release-lib.sh). Then boink's own
# download: spa naming the web bundle by the local server's URL, in a second new home without
# it: `boink build --check` must download it (`roc deps`) and build on check/. The apps:
# tests/release/apps/spa (hand-written, with the components) and examples/todomvc
# (templates).
#
# The spec stages (STAGES has `spec`; scripts/release-spec.sh makes their assets): `boink test`
# of the web template (templates/new/web, with src/specs/counter.scm) on the release, the platform
# named by the local server's URL, so boink downloads urls.txt, SHA256SUMS and the spec archive
# from beside the bundle, as from a release page. Only roc, boink and zig (the link of the
# native host) and the system's curl and tar on PATH, the first home:
#   native   plain `boink test` (the default host of a web app): roc downloads
#            roc-boink-spec-platform (its row of urls.txt), and the spec passes on its prebuilt host
#   web      `boink test --host=web`: the spec archive's runner and test scripts, the bundle's
#            dev/www/. It needs a browser and a driver: BOINK_SPEC_BROWSER_DIR and
#            BOINK_SPEC_DRIVER_DIR (CI: the checkout's tools/ms-playwright and
#            tools/playwright/node_modules/.bin); without them the row is only reported
#
# Usage: scripts/release-stages.sh DIST WORK   (ROC and BOINK override tools/roc/roc and
# zig-out/bin/boink, ZIG tools/zig/zig; WORK is replaced and must be in this tree, for the
# relative paths of the path builds). STAGES: the words `web` (every check above the spec
# stages) and `spec`; default both. WORK/stages.tsv: one row per check, `app stage check sha256
# against-sha256 bytes verdict`.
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
zig=${ZIG:-tools/zig/zig}
zig=$(cd "$(dirname "$zig")" && pwd)/$(basename "$zig")
stages=${STAGES:-web spec}
want() { [[ " $stages " == *" $1 "* ]]; }
for s in $stages; do case $s in web | spec) ;; *) echo "release-stages: STAGES: no stage $s (web, spec)" >&2; exit 2 ;; esac; done
export TMPDIR=${TMPDIR:-$root/.tmp/tmp}
. scripts/release-lib.sh

die() { echo "release-stages: $*" >&2; exit 1; }

rm -rf "$work"
mkdir -p "$work/bin" "$work/tmp" "$work/url" "$work/path" "$work/out"
work=$(cd "$work" && pwd)
case $work in "$root"/*) ;; *) die "$work is not in $root" ;; esac
ln -s "$roc" "$work/bin/roc"
ln -s "$boink" "$work/bin/boink"
ln -s "$zig" "$work/bin/zig"
serve_pid= dev_pid=
trap '[ -z "$dev_pid" ] || kill "$dev_pid" 2>/dev/null; [ -z "$serve_pid" ] || kill "$serve_pid" 2>/dev/null' EXIT
new_home "$work/home"
serve_dir "$dist" "$work" || exit 1
for name in roc-boink-core roc-boink-html roc-boink-html-widgets; do
  f=$(url_of $name "$dist") || die "no $name in $dist/urls.txt"
  fetch "$work/home" "$work" "${f##*/}" package || exit 1
done
web=$(url_of roc-boink-web "$dist") || die "no roc-boink-web in $dist/urls.txt"
local_web="http://127.0.0.1:$serve_port/${web##*/}"
hash=${web##*-}
# The apps name the web bundle by its release URL, as a user's do; roc finds it in the cache by
# its hash (the release URL text also fixes the function order, see above).
fetch "$work/home" "$work" "${web##*/}" platform || exit 1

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
cache=$work/home/.cache/roc/packages/${hash%.tar.zst}
tsv=$work/stages.tsv
: >"$tsv"
fails=0
sha() { if [ -f "$1" ]; then sha256sum <"$1" | cut -c1-64; else echo -; fi; }
# row APP STAGE CHECK OK SHA AGAINST BYTES [LOG...]: record a row; OK is 1, 0 or `report`
# (a row that does not fail).
row() {
  local app=$1 st=$2 what=$3 ok=$4 s=$5 against=$6 bytes=$7 verdict f
  shift 7
  case $ok in 1) verdict=pass ;; report) verdict=report ;; *) verdict=FAIL ;; esac
  printf '%s\t%s\t%s\t%s\t%s\t%s\t%s\n' "$app" "$st" "$what" "$s" "$against" "$bytes" "$verdict" >>"$tsv"
  echo "$(printf '%-6s' "$verdict") $app $st: $what" >&2
  [ $verdict = FAIL ] || return 0
  fails=$((fails + 1))
  for f in "$@"; do [ ! -s "$f" ] || { echo "--- $f" >&2; tail -n 40 "$f" >&2; }; done
}
# equal APP STAGE WHAT A B FAILS LOG...: A and B are the same file (FAILS 0: only report).
equal() {
  local app=$1 st=$2 what=$3 a=$4 b=$5 hard=$6 sa sb ok bytes=-
  shift 6
  sa=$(sha "$a") sb=$(sha "$b")
  [ ! -f "$a" ] || bytes=$(wc -c <"$a")
  if [ "$sa" != - ] && [ "$sa" = "$sb" ]; then ok=1; elif [ "$hard" = 1 ]; then ok=0; else ok=report; fi
  [ "$ok" != report ] || what="$what (differs: roc orders functions by the path or URL text of a package)"
  row "$app" "$st" "$what" "$ok" "$sa" "$sb" "$bytes" "$@"
}
# exports WASM: the export names of a wasm module, one per line.
exports() {
  python3 -I - "$1" <<'PY'
import sys
d = open(sys.argv[1], "rb").read()
def leb(i):
    n = s = 0
    while True:
        b = d[i]; i += 1; n |= (b & 0x7F) << s; s += 7
        if b < 0x80: return n, i
i = 8
while i < len(d):
    sid = d[i]; size, i = leb(i + 1); end = i + size
    if sid == 7:
        count, i = leb(i)
        for _ in range(count):
            l, i = leb(i); print(d[i:i + l].decode()); i += l
            i += 1; _, i = leb(i)
    i = end
PY
}
# marker APP STAGE WASM NAME: WASM exports NAME.
marker() {
  local ok=0
  [ -f "$3" ] && exports "$3" | grep -qx "$4" && ok=1
  row "$1" "$2" "exports $4" $ok "$(sha "$3")" - -
}
# differs APP STAGE WASM RELEASE: WASM is not the release build.
differs() {
  local ok=0
  [ -f "$3" ] && ! cmp -s "$3" "$4" && ok=1
  row "$1" "$2" "is not the release build" $ok "$(sha "$3")" "$(sha "$4")" -
}
# same_shape APP URL_WASM PATH_WASM LOG...: the release rows. The two files have the same
# size and the same sections (ids and sizes), and the sections that do not hang on the
# function order are byte-equal: import, memory, global, export, data, custom. Type, function,
# element and code may differ in order (see above). Then the size against perf/sizes.tsv's
# record of the app, where it has one.
same_shape() {
  local app=$1 u=$2 p=$3 out ok rec
  shift 3
  out=$(python3 -I - "$u" "$p" <<'PY' 2>&1
import sys
def leb(d, i):
    n = s = 0
    while True:
        b = d[i]; i += 1; n |= (b & 0x7F) << s; s += 7
        if b < 0x80:
            return n, i
def sections(path):
    d = open(path, "rb").read()
    out, i = [], 8
    while i < len(d):
        sid = d[i]; size, i = leb(d, i + 1)
        out.append((sid, d[i:i + size])); i += size
    return d, out
(da, a), (db, b) = sections(sys.argv[1]), sections(sys.argv[2])
bad = []
if len(da) != len(db):
    bad.append(f"size {len(da)} B against {len(db)} B")
if [(s, len(x)) for s, x in a] != [(s, len(x)) for s, x in b]:
    bad.append("the section ids or sizes differ")
else:
    bad += [f"section {s} differs" for (s, x), (_, y) in zip(a, b) if s in (0, 2, 5, 6, 7, 11) and x != y]
print("; ".join(bad) or f"{len(da)} B, same sections; data, imports, exports, memory, globals and custom sections equal")
sys.exit(1 if bad else 0)
PY
  ) && ok=1 || ok=0
  row "$app" release "the URL build has the path build's size and sections: $out" $ok "$(sha "$u")" "$(sha "$p")" - "$@"
  rec=$(awk -v k="web/size/$app.wasm" '$1 == k { print $2 }' perf/sizes.tsv)
  [ -n "$rec" ] || return 0
  [ -f "$u" ] && [ "$(wc -c <"$u")" = "$rec" ] && ok=1 || ok=0
  row "$app" release "the size is perf/sizes.tsv's record ($rec B)" $ok "$(sha "$u")" - "$( [ -f "$u" ] && wc -c <"$u" || echo -)"
}

# The spec stages (see the top): plain `boink test`, then `--host=web`, of the web template.
spec_stages() {
  local d=$work/url/spec-template o=$work/out/spec spec_url spec_hash ok
  local -a env_run=(env -i PATH="$work/bin:/usr/bin:/bin" HOME="$work/home" TMPDIR="$work/tmp")
  mkdir -p "$d" "$o"
  cp -r templates/new/web/. "$d/"
  header "$d/src/app.roc" "pf=$local_web" "core=$(url_of roc-boink-core "$dist")" "html=$(url_of roc-boink-html "$dist")"
  spec_url=$(url_of roc-boink-spec-platform "$dist") || { row web-template spec "urls.txt has a roc-boink-spec-platform row" 0 - - -; return; }
  spec_hash=${spec_url##*-}
  spec_hash=${spec_hash%.tar.zst}
  (cd "$d" && "${env_run[@]}" boink test) >"$o/native.log" 2>&1 && ok=1 || ok=0
  grep -q '^specs (native): 1 of 1 passed' "$o/native.log" || ok=0
  row web-template spec "boink test (native host) passes on the release" $ok - - - "$o/native.log"
  [ -f "$work/home/.cache/roc/packages/$spec_hash/targets/x64glibc/host.o" ] && ok=1 || ok=0
  row web-template spec "roc downloaded roc-boink-spec-platform, with its prebuilt host" $ok - - -
  if [ -z "${BOINK_SPEC_BROWSER_DIR:-}" ] || [ -z "${BOINK_SPEC_DRIVER_DIR:-}" ]; then
    row web-template spec "boink test --host=web: not run (no BOINK_SPEC_BROWSER_DIR and BOINK_SPEC_DRIVER_DIR)" report - - -
    return
  fi
  # The checkout's driver is a Node script: Node on PATH too.
  (cd "$d" && "${env_run[@]}" PATH="$work/bin:$root/tools/node/bin:/usr/bin:/bin" BOINK_SPEC_BROWSER_DIR="$BOINK_SPEC_BROWSER_DIR" \
    BOINK_SPEC_DRIVER_DIR="$BOINK_SPEC_DRIVER_DIR" boink test --specs-only --host=web) >"$o/web.log" 2>&1 && ok=1 || ok=0
  grep -q '^specs (web): 1 of 1 passed' "$o/web.log" || ok=0
  row web-template spec "boink test --host=web passes on the release (the spec archive's runner)" $ok - - - "$o/web.log"
}
if want spec; then spec_stages; fi
if ! want web; then
  cat "$tsv"
  [ $fails = 0 ] || die "$fails of the stage checks failed (rows in $tsv)"
  echo "release-stages: ok" >&2
  exit 0
fi

# The bundle has each script of the web platform, for `boink build` and for `boink dev`.
lost=
for f in platforms/web/www/*.js; do
  f=$(basename "$f")
  case $f in test-*.js | check-repairs.js) continue ;; esac
  [ "$f" = dev-client.js ] || [ -s "$cache/www/$f" ] || lost="$lost www/$f"
  [ -s "$cache/dev/www/$f" ] || lost="$lost dev/www/$f"
done
[ -z "$lost" ] && ok=1 || ok=0
row web bundle "www/ and dev/www/ have each script of platforms/web/www (missing:${lost:- none})" $ok - - -

for src in tests/release/apps/spa examples/todomvc; do
  app=$(basename "$src")
  u=$work/url/$app x=$work/url/$app-ref r=$work/url/$app-release p=$work/path/$app o=$work/out/$app
  for d in "$u" "$x" "$r" "$p"; do mkdir -p "$d" && cp -r "$src/." "$d/" && rm -rf "$d/.boink"; done
  for d in "$u" "$x" "$r"; do
    header "$d/app.roc" "pf=$web" "core=$(url_of roc-boink-core "$dist")" "html=$(url_of roc-boink-html "$dist")"
    ! grep -q '^	ui: ' "$d/app.roc" || header "$d/app.roc" "ui=$(url_of roc-boink-html-widgets "$dist")"
  done
  header "$p/app.roc" "pf=$(rel "$root/platforms/web/main.roc" "$p")" "core=$(rel "$root/packages/core/main.roc" "$p")" "html=$(rel "$root/packages/html/main.roc" "$p")"
  ! grep -q '^	ui: ' "$p/app.roc" || header "$p/app.roc" "ui=$(rel "$root/packages/ui/main.roc" "$p")"
  mkdir -p "$o"
  template=0
  ! compgen -G "$src/*.boink" >/dev/null || template=1

  # release: boink build (a template app's modules in its copy, .boink/app/; plain roc otherwise).
  user "$r" boink build --opt=size "${wasm[@]}" --output="$o/url-release.wasm" app.roc >"$o/url-release.log" 2>&1
  scripts/roc-build-app.sh "$roc" size "$p/app.roc" "$o/path-release.wasm" release >"$o/path-release.log" 2>&1
  same_shape "$app" "$o/url-release.wasm" "$o/path-release.wasm" "$o/url-release.log" "$o/path-release.log"
  equal "$app" release "the URL build is byte for byte the path build" "$o/url-release.wasm" "$o/path-release.wasm" 0

  # site: `boink build` with no --output writes dist/ (RT16): the bundle's runtime and add-ons
  # under hashed names, and the wasm of the release build above.
  user "$r" boink build --opt=size "${wasm[@]}" app.roc >"$o/site.log" 2>&1
  site=$r/dist
  h8() { sha256sum <"$1" | cut -c1-8; }
  want=$(printf '%s\n' index.html 404.html .nojekyll _boink/boot.js \
    "_boink/runtime.$(h8 "$dist/roc-boink-runtime.js").js" \
    "_boink/router.$(h8 "$dist/roc-boink-router.js").js" \
    "_boink/pointer.$(h8 "$dist/roc-boink-pointer.js").js" \
    "_boink/stream.$(h8 "$dist/roc-boink-stream.js").js" \
    "_boink/locks.$(h8 "$dist/roc-boink-locks.js").js" \
    "_boink/observe.$(h8 "$dist/roc-boink-observe.js").js" \
    "_boink/app.$(h8 "$o/url-release.wasm").wasm" | LC_ALL=C sort)
  have=$(cd "$site" 2>/dev/null && find . -type f -printf '%P\n' | LC_ALL=C sort)
  # Every wanted file is there; the only others are the host files of the site (RT16g), licenses/boink.md and the default favicon of an app with no icon (favicon.svg, favicon.ico).
  missing=$(comm -23 <(printf '%s\n' "$want") <(printf '%s\n' "$have") | tr '\n' ' ')
  extra=$(comm -13 <(printf '%s\n' "$want") <(printf '%s\n' "$have") | grep -vxE '_redirects|_headers|staticwebapp.config.json|.htaccess|favicon.svg|favicon.ico|licenses/boink.md' | tr '\n' ' ')
  ok=0
  [ -z "$missing" ] && [ -z "$extra" ] && [ -f "$r/.boink/app/site-manifest" ] && ok=1
  echo "site listing of $app: missing: ${missing:-none}; unexpected: ${extra:-none}" >&2
  row "$app" site "dist/ lists the boot and the release's runtime, add-ons and wasm by hash (missing: ${missing:-none}; unexpected: ${extra:-none})" $ok "$(sha "$site/index.html")" - - "$o/site.log"
  ok=0
  python3 -I tests/release/app_licenses.py --mutants "$site" >"$o/licenses.log" 2>&1 && ok=1
  row "$app" licenses "dist/licenses has the texts of the code in the site ($(head -1 "$o/licenses.log"))" $ok "$(sha "$site/licenses/boink.md")" - - "$o/licenses.log"

  # check: boink builds on check/ of the bundle.
  user "$u" boink build --check --opt=size "${wasm[@]}" --output="$o/url-check.wasm" app.roc >"$o/url-check.log" 2>&1
  user "$x" boink build --replace-dep "$web" "$cache/check/main.roc" --opt=size "${wasm[@]}" --output="$o/ref-check.wasm" app.roc >"$o/ref-check.log" 2>&1
  equal "$app" check "the staged build is the reference build" "$o/url-check.wasm" "$o/ref-check.wasm" 1 "$o/url-check.log" "$o/ref-check.log"
  differs "$app" check "$o/url-check.wasm" "$o/url-release.wasm"
  marker "$app" check "$o/url-check.wasm" debug_on
  scripts/roc-build-app.sh "$roc" size "$p/app.roc" "$o/path-check.wasm" >"$o/path-check.log" 2>&1
  equal "$app" check "the URL build is the path build" "$o/url-check.wasm" "$o/path-check.wasm" 0

  # dev: the build line of `boink dev`.
  user "$u" boink build --dev-keep --opt=dev "${wasm[@]}" --output="$o/url-dev.wasm" app.roc >"$o/url-dev.log" 2>&1
  if [ $template = 1 ]; then stage=dev mark=dev_specs; else stage=check mark=debug_on; fi
  user "$x" boink build --dev-keep --replace-dep "$web" "$cache/$stage/main.roc" --opt=dev "${wasm[@]}" --output="$o/ref-dev.wasm" app.roc >"$o/ref-dev.log" 2>&1
  equal "$app" dev "the staged build is the reference build ($stage/)" "$o/url-dev.wasm" "$o/ref-dev.wasm" 1 "$o/url-dev.log" "$o/ref-dev.log"
  differs "$app" dev "$o/url-dev.wasm" "$o/url-release.wasm"
  marker "$app" dev "$o/url-dev.wasm" $mark
  (cd "$p" && "$boink" build --roc="$roc" --dev-keep --opt=dev "${wasm[@]}" --output="$o/path-dev.wasm" app.roc) >"$o/path-dev.log" 2>&1
  equal "$app" dev "the URL build is the path build" "$o/url-dev.wasm" "$o/path-dev.wasm" 0
done

# boink's own download: spa naming the bundle by the local server's URL, in a second home that
# has core, html and ui but not the web bundle; `boink build --check` runs `roc deps` first.
home2=$work/home2 d=$work/url/spa-download o=$work/out/download
new_home "$home2"
for name in roc-boink-core roc-boink-html roc-boink-html-widgets; do
  f=$(url_of $name "$dist")
  fetch "$home2" "$work" "${f##*/}" package || exit 1
done
mkdir -p "$d" "$o"
cp -r tests/release/apps/spa/. "$d/"
header "$d/app.roc" "pf=$local_web" "core=$(url_of roc-boink-core "$dist")" "html=$(url_of roc-boink-html "$dist")" "ui=$(url_of roc-boink-html-widgets "$dist")"
cache2=$home2/.cache/roc/packages/${hash%.tar.zst}
if [ -e "$cache2" ]; then ok=0; else ok=1; fi
row spa download "the second home has no web bundle" $ok - - -
(cd "$d" && env -i PATH="$work/bin" HOME="$home2" TMPDIR="$work/tmp" boink build --check --opt=size "${wasm[@]}" --output="$o/check.wasm" app.roc) >"$o/check.log" 2>&1
if [ -f "$cache2/check/main.roc" ]; then ok=1; else ok=0; fi
row spa download "boink downloaded the bundle (roc deps)" $ok - - - "$o/check.log"
marker spa download "$o/check.wasm" debug_on

# `boink dev` on todomvc named by the release URL (the first home): its server serves the files
# of the bundle's dev/www/ (a mark in the cached runtime.js and dev-client.js, which the checkout's
# files do not have, shows which directory it reads), the page loads, and the page's wasm is the
# dev build (it exports dev_specs). Ended by its PID.
d=$work/url/todomvc-dev o=$work/out/dev-server
mkdir -p "$d" "$o"
cp -r examples/todomvc/. "$d/"
rm -rf "$d/.boink"
header "$d/app.roc" "pf=$web" "core=$(url_of roc-boink-core "$dist")" "html=$(url_of roc-boink-html "$dist")"
port=$(scripts/free-port.sh 1 auto) || die "no free port"
for f in runtime.js dev-client.js; do printf '\n// release-stages: the bundle\n' >>"$cache/dev/www/$f"; done
(cd "$d" && exec timeout 120 env -i PATH="$work/bin" HOME="$work/home" TMPDIR="$work/tmp" boink dev --port="$port" --max-seconds=100 app.roc) >"$o/dev.log" 2>&1 &
dev_pid=$!
for _ in $(seq 900); do
  grep -q 'boink dev: build 1 \(ok\|failed\)' "$o/dev.log" && break
  kill -0 "$dev_pid" 2>/dev/null || break
  sleep 0.1
done
ok=0
grep -q 'boink dev: build 1 ok' "$o/dev.log" && ok=1
row todomvc dev-server "boink dev built the app" $ok - - - "$o/dev.log"
python3 -I - "$port" "$o" <<'PY' >"$o/fetch.log" 2>&1
import sys, urllib.request
port, out = sys.argv[1:]
for name, url in (("index.html", "/"), ("dev.js", "/__boink/dev.js"), ("app.wasm", "/_boink/app.wasm"), ("runtime.js", "/_boink/runtime.js")):
    with urllib.request.urlopen(f"http://127.0.0.1:{port}{url}", timeout=20) as r:
        open(f"{out}/{name}", "wb").write(r.read())
PY
ok=0
grep -q '/__boink/dev.js' "$o/index.html" 2>/dev/null && cmp -s "$o/dev.js" "$cache/dev/www/dev-client.js" && ok=1
row todomvc dev-server "the page loads, with the bundle's dev client" $ok "$(sha "$o/dev.js")" "$(sha "$cache/dev/www/dev-client.js")" - "$o/fetch.log"
# The served runtime.js is the bundle's with the keep line (two lines) added.
sed '/^  \/\/ boink dev (D4d): /,+1d' "$o/runtime.js" >"$o/runtime.bundle.js" 2>/dev/null
ok=0
! cmp -s "$o/runtime.js" "$o/runtime.bundle.js" && cmp -s "$o/runtime.bundle.js" "$cache/dev/www/runtime.js" && ok=1
row todomvc dev-server "the server serves the bundle's dev/www/runtime.js with the keep line" $ok "$(sha "$o/runtime.bundle.js")" "$(sha "$cache/dev/www/runtime.js")" - "$o/fetch.log"
marker todomvc dev-server "$o/app.wasm" dev_specs
kill "$dev_pid" 2>/dev/null
wait "$dev_pid" 2>/dev/null
dev_pid=
cat "$tsv"
[ $fails = 0 ] || die "$fails of the stage checks failed (rows in $tsv)"
echo "release-stages: ok" >&2
