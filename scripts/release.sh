#!/usr/bin/env bash
# Bundle the layers of Boink as Roc packages for a release:
#   roc-boink-core                 the core package (layer 2): packages/core
#   roc-boink-html                 the HTML package (layer 3): packages/html
#   roc-boink-html-widgets         the components package: packages/ui (alias `ui`)
#   roc-boink-valid                the validation package: packages/valid (alias `valid`); it
#                                  depends on nothing, so a Roc server shares a schema with
#                                  the client
#   roc-boink-markdown             the Markdown package: packages/markdown (alias `md`); it
#                                  depends on nothing
#   roc-boink-rocl, rocl           the reader of .rocl files and its program: packages/rocl and
#                                  programs/rocl (scripts/release-rocl.sh)
#   roc-boink-appkit               the macOS controls package: packages/macos (alias `macos`;
#                                  the macOS platform bundle names it, scripts/release-macos.sh)
#   roc-boink-web                  the web platform (layer 1), one bundle for every stage of an
#                                  app: its root is platforms/web with the release host, so
#                                  `roc build app.roc` is the production build; check/ is the
#                                  platform with the check host and the render law check (the
#                                  debug build of an app; runtime `check: true`); dev/ is the
#                                  dev platform of `boink dev` (the dev host, `dev_specs`) with
#                                  the files of its server (www/: dev-client.js, runtime.js
#                                  and the add-ons; the server is part of boink). boink picks check/ or dev/
#                                  with `--replace-dep <URL> <roc cache>/<hash>/check/main.roc`
#                                  (zig/boink/src/stage.zig). Plain and template apps share it.
#   rocco                          the adapter of the rocconstein game packages: packages/rocco
#                                  (alias `rocco`; `roc-boink/rocco` in a Talon registry). Its
#                                  `core` path becomes the core URL of this release, and each
#                                  path into .tmp/rocconstein the URL of that package in the
#                                  rocconstein release that ROCCONSTEIN_URLS names.
# Apps keep short header aliases (`pf`, `core`, `html`, `ui`): Roc aliases cannot contain `-`.
# The runtime.js of roc-boink-web's root and roc-boink-runtime.js (the file a page hosts, for a
# check build too) has no comments (`boink strip-js`, SJ1); dev/www/ keeps
# platforms/web/www/runtime.js as it is, for `boink dev`. The add-ons are the same: router.js
# (RT4), pointer.js (EV2), stream.js (F10), locks.js (ST10), gpu.js (GPU1), jobs.js (core Worker),
# game.js (core Frame), send.js (`Gpu.send!`), render.js (core Render), controls.js (core Controls), devices.js (core Facts and the gamepads of
# Controls), assets.js (core Asset), pictures.js (its pictures and mip levels), packs.js (its packed slices, with packs.decode.wasm and packs.heights.wasm), blocks.js (its packed pictures as GPU blocks), text.js (core TextRaster), audio.js (core Audio, with its
# audio.*.wasm when they are there), saves.js (core Saves) and tape.js (the recorder of core Tape): www/<name>.js of the bundle and the assets roc-boink-router.js,
# roc-boink-pointer.js, roc-boink-stream.js, roc-boink-locks.js, roc-boink-gpu.js, roc-boink-jobs.js,
# roc-boink-game.js, roc-boink-send.js, roc-boink-render.js, roc-boink-controls.js, roc-boink-devices.js,
# roc-boink-assets.js, roc-boink-pictures.js, roc-boink-packs.js, roc-boink-blocks.js, roc-boink-text.js, roc-boink-audio.js, roc-boink-saves.js and
# roc-boink-tape.js.
#
# Usage: scripts/release.sh [version] [base_url] [out_dir]   (an empty argument: the default)
#   version   MAJOR.MINOR.PATCH, default .version of build.zig.zon (scripts/zon-version.sh)
#   base_url  where the bundles will be downloaded from, default
#             https://github.com/Karakatiza666/roc-boink/releases/download/<version>
#   out_dir   default dist/<version>; replaced as a whole, only after every check passed
#
# Environment, required: ROCCONSTEIN_URLS, the urls.txt of a rocconstein release (a path from the
# repo root, or absolute; one `<name> <url>` line for each bundle, dependencies first). When the
# bundle files lie beside it (the out_dir of rocconstein's scripts/release.sh, a dry run), the
# checks take them from there; else Roc downloads them from their URLs. ROCCONSTEIN_URLS=none
# makes a release without rocco, for CI and local builds before rocconstein has a release; never
# publish one.
#
# A bundle file is `<name>-<hash>.tar.zst`. The hash of its content is the name that `roc
# bundle` gives it, and Roc checks it. The rest of the URL is the identity of the package for
# Roc: two packages of one release must have two names, a name is the same in every release,
# and it holds no version (the directory has it). roc-boink-html and the platforms hold the
# URL of roc-boink-core, so core gets its name before they are bundled. Every header of a
# release names core by that one URL (one-core rule), which the script checks.
#
# A release needs a clean tree: tracked changes, or untracked files under the source dirs of a
# release (release_dirty in release-lib.sh), fail the script at its start and again before it
# writes manifest.json, and name the first dirty paths. Logs and caches of a CI runner (the
# checkout root, .tmp/) do not count. RELEASE_ALLOW_DIRTY=1 is for local experiments only
# (never a published release): it warns and the commit of manifest.json gets `-dirty`.
#
# manifest.json: version, commit (with `-dirty` when the tree has changes), run (GITHUB_RUN_ID),
# roc (the compiler's version), base_url, and for each bundle and the runtime its name, hash
# (bundles), file, url, sha256 and bytes. The SDK scripts take the URLs from it.
#
# At the end it checks the release as an app sees it: an empty home and Roc cache, filled from
# a local server of the new directory, then `roc deps` and `roc check` of apps that name the
# release URLs, and scripts/release-stages.sh: apps on the one web URL built release with
# plain roc (the size and sections of the path build) and check and dev with boink (the build
# with the replacement given by hand). Upload the files of out_dir to base_url.
#
# Needs the hosts and boink: run `tools/zig/zig build` first (`zig build release` does it).
. "$(dirname "$0")/roc-env.sh"
set -euo pipefail
shopt -s inherit_errexit
cd "$(dirname "$0")/.."
root=$(pwd)
version=${1:-$(scripts/zon-version.sh)}
base=${2:-https://github.com/Karakatiza666/roc-boink/releases/download/$version}
base=${base%/}
out=${3:-dist/$version}
roc=${ROC:-tools/roc/roc}
roc=$(cd "$(dirname "$roc")" && pwd)/$(basename "$roc")
export TMPDIR=${TMPDIR:-$root/.tmp/tmp}
mkdir -p "$TMPDIR" .tmp/release
die() { echo "release.sh: $*" >&2; exit 1; }
. scripts/release-lib.sh
. scripts/release-rocl.sh
# Early: a dirty tree fails in seconds (checked again before the manifest).
[ "$(git rev-parse HEAD 2>/dev/null || echo unknown)" = unknown ] || release_guard >/dev/null || die "the tree is dirty"


[[ $version =~ ^[0-9]+\.[0-9]+\.[0-9]+$ ]] || die "the version $version is not MAJOR.MINOR.PATCH"
for h in "" release/ dev/; do
  [ -f "platforms/web/targets/${h}wasm32/host.wasm" ] || die "hosts not built: run tools/zig/zig build"
done
export_targets=$(plugin_targets) && [ -n "$export_targets" ] || die "zig/boink/src/roc_target.zig names no target"
while read -r t inputs; do
  for f in $inputs; do
    [ -s "platforms/web/targets/export/$t/$f" ] || die "platforms/web/targets/export/$t/$f is missing: run tools/zig/zig build export-host"
  done
done <<<"$export_targets"
# boink makes the platform flavors (`boink flavor`) and strips the comments of the release
# runtime.js (`boink strip-js`); `zig build release` builds it and sets BOINK.
boink=${BOINK:-zig-out/bin/boink}
[ -x "$boink" ] || die "$boink is missing: run tools/zig/zig build boink"
python3 -I scripts/licenses-check.py || die "the license files do not agree with the tree"
rocconstein=${ROCCONSTEIN_URLS:-}
[ -n "$rocconstein" ] || die "ROCCONSTEIN_URLS is not set: the bundle rocco names a rocconstein release. Give its urls.txt (https://github.com/Karakatiza666/rocconstein/releases/download/0.1.0/urls.txt, or that of a dry run); ROCCONSTEIN_URLS=none leaves rocco out (never for a published release)"
if [ "$rocconstein" = none ]; then
  echo "release.sh: WARNING: ROCCONSTEIN_URLS=none: this release has no rocco bundle and must not be published" >&2
else
  [ -f "$rocconstein" ] || die "ROCCONSTEIN_URLS: no file $rocconstein"
  # Every row: a name, and the URL of its bundle, all in one folder (one release).
  python3 -I - "$rocconstein" <<'PY' || die "ROCCONSTEIN_URLS: $rocconstein is not the urls.txt of a rocconstein release"
import re, sys
rows = [l.split() for l in open(sys.argv[1]) if l.strip()]
folders = set()
for row in rows:
    m = len(row) == 2 and re.fullmatch(r"(https://\S+)/" + re.escape(row[0]) + r"-[1-9A-HJ-NP-Za-km-z]+\.tar\.zst", row[1])
    if not m:
        sys.exit(f"not a row `<name> https://.../<name>-<hash>.tar.zst`: {' '.join(row)}")
    folders.add(m.group(1))
if len(folders) != 1:
    sys.exit(f"the rows are not one release: {sorted(folders)}")
PY
fi
# Only a release is replaced: an out_dir with other content is a wrong path.
if [ -d "$out" ] && [ -n "$(ls -A "$out")" ] && [ ! -f "$out/urls.txt" ]; then
  die "$out is not empty and holds no release (no urls.txt)"
fi

stage=$(mktemp -d "$root/.tmp/release/$version.XXXXXX")
serve_pid=
trap '[ -z "$serve_pid" ] || kill "$serve_pid" 2>/dev/null || true; rm -rf "$stage"' EXIT
trap 'exit 143' TERM
new="$stage/out"
home="$stage/home"
mkdir -p "$new"
new_home "$home"
serve_dir "$new" "$stage"

# rocconstein_fetch HOME: the rocconstein bundles that lie beside ROCCONSTEIN_URLS into the Roc
# cache of HOME, in the order of that file (dependencies first). They are served from a folder of
# `new` that is removed again: they are no part of this release. Without them, Roc downloads.
rocconstein_fetch() {
  local dir name url file n=0 rows=0
  dir=$(dirname "$rocconstein")
  while read -r name url; do
    [ -n "$name" ] || continue
    rows=$((rows + 1))
    [ ! -f "$dir/${url##*/}" ] || n=$((n + 1))
  done <"$rocconstein"
  [ "$n" -ne 0 ] || return 0
  [ "$n" -eq "$rows" ] || die "$dir holds $n of the $rows bundles of $rocconstein: all or none"
  mkdir -p "$new/rocconstein"
  while read -r name url; do
    [ -n "$name" ] || continue
    file=${url##*/}
    cp "$dir/$file" "$new/rocconstein/"
    fetch "$1" "$stage" "rocconstein/$file" package || die "cannot fetch the rocconstein bundle $file"
  done <"$rocconstein"
  rm -rf "$new/rocconstein"
}

# Layer 2: packages/core.
mkdir "$stage/roc-boink-core"
cp packages/core/*.roc "$stage/roc-boink-core/"
notices "$stage/roc-boink-core"
core_file=$(bundle roc-boink-core)
core_url="$base/$core_file"
fetch "$home" "$stage" "$core_file" package

# Layer 3: packages/html.
mkdir "$stage/roc-boink-html"
cp packages/html/*.roc "$stage/roc-boink-html/"
notices "$stage/roc-boink-html"
replace "$stage/roc-boink-html/main.roc" 'core: "../core/main.roc"' "core: \"$core_url\""
html_file=$(bundle roc-boink-html)
html_url="$base/$html_file"

# The components on layer 3: packages/ui, with ui.css (Ui.roc imports it as text).
mkdir "$stage/roc-boink-html-widgets"
cp packages/ui/*.roc packages/ui/*.css "$stage/roc-boink-html-widgets/"
notices "$stage/roc-boink-html-widgets"
replace "$stage/roc-boink-html-widgets/main.roc" 'core: "../core/main.roc"' "core: \"$core_url\""
replace "$stage/roc-boink-html-widgets/main.roc" 'html: "../html/main.roc"' "html: \"$html_url\""
fetch "$home" "$stage" "$html_file" package
ui_file=$(bundle roc-boink-html-widgets)
ui_url="$base/$ui_file"

# The validation package: no dependency (not even core), no edit of its header.
mkdir "$stage/roc-boink-valid"
cp packages/valid/*.roc "$stage/roc-boink-valid/"
notices "$stage/roc-boink-valid"
valid_file=$(bundle roc-boink-valid)
valid_url="$base/$valid_file"

# The Markdown package: no dependency (not even core), no edit of its header.
mkdir "$stage/roc-boink-markdown"
cp packages/markdown/*.roc "$stage/roc-boink-markdown/"
notices "$stage/roc-boink-markdown"
markdown_file=$(bundle roc-boink-markdown)
markdown_url="$base/$markdown_file"

# The program `rocl` and its package.
release_rocl "$base"

# The macOS controls on layer 3: packages/macos. The Mac job makes the same bundle itself
# (scripts/release-macos.sh); scripts/release-check-macos.sh compares the two manifests.
mkdir "$stage/roc-boink-appkit"
cp packages/macos/*.roc "$stage/roc-boink-appkit/"
notices "$stage/roc-boink-appkit"
replace "$stage/roc-boink-appkit/main.roc" 'core: "../core/main.roc"' "core: \"$core_url\""
appkit_file=$(bundle roc-boink-appkit)

# The adapter of the rocconstein packages: packages/rocco. rocconstein_deps: its header lines
# that name rocconstein, for the check app below.
rocco_url=
rocconstein_deps=
if [ "$rocconstein" != none ]; then
  mkdir "$stage/rocco"
  cp packages/rocco/*.roc "$stage/rocco/"
  notices "$stage/rocco"
  replace "$stage/rocco/main.roc" 'core: "../core/main.roc"' "core: \"$core_url\""
  python3 -I - "$stage/rocco/main.roc" "$rocconstein" <<'PY' || die "the header of rocco"
import re, sys
main, urls = sys.argv[1:]
known = dict(l.split() for l in open(urls) if l.strip())
def sub(m):
    if m.group(1) not in known:
        sys.exit(f"{urls}: no row of the rocconstein package {m.group(1)}, which packages/rocco names")
    return f'"{known[m.group(1)]}"'
text = re.sub(r'"(?:\.\./)+\.tmp/rocconstein/packages/([^/"]+)/main\.roc"', sub, open(main).read())
open(main, "w").write(text)
PY
  # The comments that describe the checkout of the tree are wrong in the bundle.
  sed -i '/^## The rocconstein paths are/,/^## until rocconstein/c\## The rocconstein packages are those of one rocconstein release. Apps import this package as `rocco`.' "$stage/rocco/main.roc"
  rocconstein_deps=$(grep -E '^[[:space:]]*[a-z_]+: "https://[^"]*",$' "$stage/rocco/main.roc" | grep -vF "\"$core_url\"")
  [ -n "$rocconstein_deps" ] || die "the header of rocco names no rocconstein package"
  rocconstein_fetch "$home"
  rocco_file=$(bundle rocco)
  rocco_url="$base/$rocco_file"
fi

# Layer 1: platforms/web, one bundle (FL1 F6). Roc enters a URL platform only through main.roc
# of its bundle, so the root is the release platform, and check/ and dev/ are the check and dev
# platforms as whole directories (their three small modules repeated; the license files at the
# root only); boink builds on them with `--replace-dep` (zig/boink/src/stage.zig). Each main.roc
# is the flavor of `boink flavor` (docs/BUILD_FLAVORS.md) with the bundle edits only: no header
# line, the core URL, the `law` package as a module of the platform (so the bundle has no path
# dependency), and the host in targets/wasm32/.
platform() { # DIR AXES
  local dir=$1 axes=$2 law=check tdir=""
  case ,$axes, in *,release,*) law=release tdir=release/ ;; *,dev,*) tdir=dev/ ;; esac
  mkdir -p "$dir/targets/wasm32"
  cp platforms/web/Host.roc platforms/web/Task.roc platforms/web/WebSocket.roc "platforms/web/law/$law/Law.roc" "$dir/"
  if [ -n "$axes" ]; then
    "$boink" flavor --platform=web --axes="$axes" platforms/web/main.roc | tail -n +2 >"$dir/main.roc"
  else
    cp platforms/web/main.roc "$dir/main.roc"
  fi
  [ -z "$tdir" ] || replace "$dir/main.roc" "inputs_dir: \"targets/$tdir\"" 'inputs_dir: "targets/"'
  replace "$dir/main.roc" 'core: "../../packages/core/main.roc"' "core: \"$core_url\""
  replace "$dir/main.roc" "		# The static render for the render law check. A release build replaces
		# it with ./law/release/main.roc (scripts/roc-build-app.sh).
		law: \"./law/$law/main.roc\",
" ''
  replace "$dir/main.roc" 'import law.Law' 'import Law'
  cp "platforms/web/targets/${tdir}wasm32/host.wasm" "$dir/targets/wasm32/"
}
web_dir=$stage/roc-boink-web
platform "$web_dir" release
platform "$web_dir/check" ""
platform "$web_dir/dev" dev
# export/: the native platform that renders an app's pages (platforms/web/export.roc, `boink
# build --export`), a whole directory too, with the inputs of each target of roc_target.zig.
mkdir -p "$web_dir/export"
cp platforms/web/{Host,ExportHost,Task,WebSocket}.roc "$web_dir/export/"
cp platforms/web/export.roc "$web_dir/export/main.roc"
replace "$web_dir/export/main.roc" 'inputs_dir: "targets/export/"' 'inputs_dir: "targets/"'
replace "$web_dir/export/main.roc" 'core: "../../packages/core/main.roc"' "core: \"$core_url\""
while read -r t inputs; do
  mkdir -p "$web_dir/export/targets/$t"
  for f in $inputs; do
    cp "platforms/web/targets/export/$t/$f" "$web_dir/export/targets/$t/"
  done
  # No debug info, no build path in a member name, a deterministic archive (RB1).
  chmod -R u+w "$web_dir/export/targets/$t"
  python3 -I scripts/release-normalize.py "$web_dir/export/targets/$t" </dev/null || die "the export host of $t was not normalized"
done <<<"$export_targets"
# runtime.js: without its comments at the root (SJ1); as it is in dev/www/, with the files of
# `boink dev` (boink serves that runtime.js).
mkdir "$web_dir/www" "$web_dir/dev/www"
strip_runtime "$web_dir/www/runtime.js"
strip_runtime "$web_dir/www/router.js" platforms/web/www/router.js
strip_runtime "$web_dir/www/pointer.js" platforms/web/www/pointer.js
strip_runtime "$web_dir/www/stream.js" platforms/web/www/stream.js
strip_runtime "$web_dir/www/locks.js" platforms/web/www/locks.js
strip_runtime "$web_dir/www/gpu.js" platforms/web/www/gpu.js
strip_runtime "$web_dir/www/jobs.js" platforms/web/www/jobs.js
strip_runtime "$web_dir/www/game.js" platforms/web/www/game.js
strip_runtime "$web_dir/www/send.js" platforms/web/www/send.js
strip_runtime "$web_dir/www/render.js" platforms/web/www/render.js
strip_runtime "$web_dir/www/controls.js" platforms/web/www/controls.js
strip_runtime "$web_dir/www/devices.js" platforms/web/www/devices.js
strip_runtime "$web_dir/www/assets.js" platforms/web/www/assets.js
strip_runtime "$web_dir/www/pictures.js" platforms/web/www/pictures.js
strip_runtime "$web_dir/www/packs.js" platforms/web/www/packs.js
strip_runtime "$web_dir/www/blocks.js" platforms/web/www/blocks.js
strip_runtime "$web_dir/www/text.js" platforms/web/www/text.js
strip_runtime "$web_dir/www/audio.js" platforms/web/www/audio.js
strip_runtime "$web_dir/www/audio.decode.js" platforms/web/www/audio.decode.js
strip_runtime "$web_dir/www/audio.opus.js" platforms/web/www/audio.opus.js
strip_runtime "$web_dir/www/saves.js" platforms/web/www/saves.js
strip_runtime "$web_dir/www/tape.js" platforms/web/www/tape.js
# Only `boink build` uses these two, for an exported site and for components of `.js` files, so they are in the bundle and no assets of their own.
strip_runtime "$web_dir/www/pages.js" platforms/web/www/pages.js
strip_runtime "$web_dir/www/js.js" platforms/web/www/js.js
cp platforms/web/www/{runtime.js,router.js,pointer.js,stream.js,locks.js,gpu.js,jobs.js,game.js,send.js,render.js,controls.js,devices.js,assets.js,pictures.js,packs.js,blocks.js,text.js,audio.js,audio.decode.js,audio.opus.js,saves.js,tape.js,pages.js,js.js,dev-client.js} "$web_dir/dev/www/"
# The wasm files of audio.js and packs.js (site.zig `addon_parts`).
for part in platforms/web/www/{audio,packs}.*.wasm; do
  if [ -f "$part" ]; then cp "$part" "$web_dir/www/" && cp "$part" "$web_dir/dev/www/"; fi
done
# A file for the bundle's root joins here: bundle() takes every file of the directory.
notices "$web_dir"
# kernel32.lib (export/targets/x64win) is made from mingw-w64's .def files.
mkdir -p "$web_dir/licenses/boink"
cp zig/boink/licenses/mingw-w64-COPYING "$web_dir/licenses/boink/"
stage_template web "$web_dir"
web=$(bundle roc-boink-web)
export_bundle_check "$new/$web" || die "the bundle $web does not hold the export host of each target"

# The runtime a page hosts, the release's: without comments, also for a check build's page.
strip_runtime "$new/roc-boink-runtime.js"
strip_runtime "$new/roc-boink-router.js" platforms/web/www/router.js
strip_runtime "$new/roc-boink-pointer.js" platforms/web/www/pointer.js
strip_runtime "$new/roc-boink-stream.js" platforms/web/www/stream.js
strip_runtime "$new/roc-boink-locks.js" platforms/web/www/locks.js
strip_runtime "$new/roc-boink-gpu.js" platforms/web/www/gpu.js
strip_runtime "$new/roc-boink-jobs.js" platforms/web/www/jobs.js
strip_runtime "$new/roc-boink-game.js" platforms/web/www/game.js
strip_runtime "$new/roc-boink-send.js" platforms/web/www/send.js
strip_runtime "$new/roc-boink-render.js" platforms/web/www/render.js
strip_runtime "$new/roc-boink-controls.js" platforms/web/www/controls.js
strip_runtime "$new/roc-boink-devices.js" platforms/web/www/devices.js
strip_runtime "$new/roc-boink-assets.js" platforms/web/www/assets.js
strip_runtime "$new/roc-boink-pictures.js" platforms/web/www/pictures.js
strip_runtime "$new/roc-boink-packs.js" platforms/web/www/packs.js
strip_runtime "$new/roc-boink-blocks.js" platforms/web/www/blocks.js
strip_runtime "$new/roc-boink-text.js" platforms/web/www/text.js
strip_runtime "$new/roc-boink-audio.js" platforms/web/www/audio.js
strip_runtime "$new/roc-boink-saves.js" platforms/web/www/saves.js
strip_runtime "$new/roc-boink-tape.js" platforms/web/www/tape.js
notices "$new"
# A release page has no directories: licenses/joy/LICENSE is licenses-joy-LICENSE there.
list=$(cd "$new" && find licenses -type f)
for f in $list; do mv "$new/$f" "$new/${f//\//-}"; done
rm -r "$new/licenses"
# Core first: fetch_all downloads the bundles in this order.
cat >"$new/urls.txt" <<TXT
roc-boink-core $core_url
roc-boink-html $html_url
roc-boink-html-widgets $ui_url
roc-boink-valid $valid_url
roc-boink-markdown $markdown_url
roc-boink-rocl $rocl_url
roc-boink-appkit $base/$appkit_file
roc-boink-web $base/$web
TXT
[ -z "$rocco_url" ] || sed -i "s|^roc-boink-web |rocco $rocco_url\n&|" "$new/urls.txt"
# The compiler and the pin of .roc-version are one: a header pins the Roc that the release was checked with.
nightly=$("$roc" version) || die "$roc version failed"
[[ $nightly =~ nightly-[0-9a-z-]+ ]] || die "$roc version names no nightly: $nightly"
nightly=${BASH_REMATCH[0]}
roc_pin=$(tr -d ' \n' <.roc-version)
[ "$roc_pin" = "$nightly" ] || die ".roc-version is $roc_pin, but $roc is $nightly: the headers pin .roc-version"
# core names roc-msgpack by its release URL; an app that imports MsgPack itself names the same URL.
msgpack_url=$(msgpack_url)
[ -n "$msgpack_url" ] || die "packages/core/main.roc names no msgpack URL"
cat >"$new/header.roc" <<ROC
# An app on Boink $version: \`main = App.{ init!, view }\`; an app with .boink templates adds
# \`ops\`: \`main = App.{ init!, view, ops }\`. \`roc build\` makes the production build; \`boink dev\`
# and \`boink check\` build on the check and dev platforms of the same bundle. The components:
# ui: "$ui_url"
# valid: "$valid_url"
# msgpack: "$msgpack_url"
app [Model, main] {
	pf: platform "$base/$web",
	core: "$core_url",
	html: "$html_url",
	roc: "$roc_pin",
}
ROC
header_msgpack "$new/header.roc" || die "header.roc"
# One core: every header of the release (but core's own) names core by its release URL, and no
# header has a path dependency, which would be a second core.
for f in "$stage"/{roc-boink-*,rocco}/main.roc "$web_dir"/{check,dev,export}/main.roc "$new"/header.roc; do
  [ -f "$f" ] || [ "$f" != "$stage/rocco/main.roc" ] || continue # ROCCONSTEIN_URLS=none
  ! grep -nE '^[^#]*: (platform )?"\.{1,2}/' "$f" >&2 || die "$f has a path dependency"
  [ "$f" = "$stage/roc-boink-core/main.roc" ] || [ "$f" = "$stage/roc-boink-valid/main.roc" ] || [ "$f" = "$stage/roc-boink-markdown/main.roc" ] || [ "$f" = "$stage/roc-boink-rocl/main.roc" ] || grep -qF "core: \"$core_url\"" "$f" || die "$f does not name $core_url"
done

commit=$(git rev-parse HEAD 2>/dev/null) || commit=unknown
if [ "$commit" != unknown ]; then
  commit+=$(release_guard) || die "the tree is dirty"
fi
python3 -I - "$new" "$version" "$commit" "${GITHUB_RUN_ID:-}" "$nightly" "$base" "$stage" "$rocl_file" <<'PY'
import hashlib, json, os, re, sys
new, version, commit, run, roc, base, stage, rocl = sys.argv[1:]
files = []
def add(name, file, url, **more):
    data = open(os.path.join(new, file), "rb").read()
    files.append({"name": name, **more, "file": file, "url": url, "sha256": hashlib.sha256(data).hexdigest(), "bytes": len(data)})
for line in open(os.path.join(new, "urls.txt")):
    name, url = line.split()
    file = url.rsplit("/", 1)[1]
    # kind: the first word of the bundle's header (platform or package); fetch_all reads it.
    head = re.sub(r"(?m)^\s*#.*\n", "", open(os.path.join(stage, name, "main.roc")).read()).split(None, 1)[0]
    if head not in ("platform", "package"):
        sys.exit(f"{name}: main.roc starts with {head!r}, not platform or package")
    add(name, file, url, kind=head, hash=file[len(name) + 1:-len(".tar.zst")])
# No header names the app `rocl`, so it is not in urls.txt.
add("rocl", rocl, f"{base}/{rocl}", kind="app", hash=rocl[len("rocl-"):-len(".tar.zst")])
add("roc-boink-runtime.js", "roc-boink-runtime.js", base + "/roc-boink-runtime.js")
add("roc-boink-router.js", "roc-boink-router.js", base + "/roc-boink-router.js")
add("roc-boink-pointer.js", "roc-boink-pointer.js", base + "/roc-boink-pointer.js")
add("roc-boink-stream.js", "roc-boink-stream.js", base + "/roc-boink-stream.js")
add("roc-boink-locks.js", "roc-boink-locks.js", base + "/roc-boink-locks.js")
add("roc-boink-gpu.js", "roc-boink-gpu.js", base + "/roc-boink-gpu.js")
add("roc-boink-jobs.js", "roc-boink-jobs.js", base + "/roc-boink-jobs.js")
add("roc-boink-game.js", "roc-boink-game.js", base + "/roc-boink-game.js")
add("roc-boink-send.js", "roc-boink-send.js", base + "/roc-boink-send.js")
add("roc-boink-render.js", "roc-boink-render.js", base + "/roc-boink-render.js")
add("roc-boink-controls.js", "roc-boink-controls.js", base + "/roc-boink-controls.js")
add("roc-boink-devices.js", "roc-boink-devices.js", base + "/roc-boink-devices.js")
add("roc-boink-assets.js", "roc-boink-assets.js", base + "/roc-boink-assets.js")
add("roc-boink-pictures.js", "roc-boink-pictures.js", base + "/roc-boink-pictures.js")
add("roc-boink-packs.js", "roc-boink-packs.js", base + "/roc-boink-packs.js")
add("roc-boink-blocks.js", "roc-boink-blocks.js", base + "/roc-boink-blocks.js")
add("roc-boink-text.js", "roc-boink-text.js", base + "/roc-boink-text.js")
add("roc-boink-audio.js", "roc-boink-audio.js", base + "/roc-boink-audio.js")
add("roc-boink-saves.js", "roc-boink-saves.js", base + "/roc-boink-saves.js")
add("roc-boink-tape.js", "roc-boink-tape.js", base + "/roc-boink-tape.js")
with open(os.path.join(new, "manifest.json"), "w") as f:
    json.dump({"version": version, "commit": commit, "run": run, "roc": roc, "base_url": base, "files": files}, f, indent=2)
    f.write("\n")
PY
(cd "$new" && find . -type f ! -name SHA256SUMS -printf '%P\n' | LC_ALL=C sort | xargs -d '\n' sha256sum >SHA256SUMS)

# The release as an app sees it: an empty home, the bundles from the local server, then apps
# that name the release URLs of the platform, core and html.
check_home="$stage/check-home"
new_home "$check_home"
# rocco's dependencies first: fetch_all fetches rocco with the others.
[ -z "$rocco_url" ] || rocconstein_fetch "$check_home"
fetch_all "$check_home" "$stage" "$new"
mkdir "$stage/check"
body='
import core.App
import core.View
import core.Ctx
import html.Html
import html.Anim

Model : { n : U64 }

init! : Str, Ctx(Model) => Model
init! = |_flags, _ctx| { n: 0 }

view : View(Model)
view = Html.el("button", [Anim.transition(Anim.fade({})), Html.on_click(|m| { n: m.n + 1 })], [Html.text_of(|m| m.n.to_str())])
'
plain='
main = App.{ init!, view }
'
ops='
import core.Template

main = App.{ init!, view, ops }

ops : (Template.Block -> Ctx(Model)), (Template.Block, View(Model) => {}) -> Template(Model)
ops = |cx, _settle!| Template.lower(view, cx)
'
check_app() { # NAME HEADER EXTRA
  local app="$stage/check/$1.roc" url log want
  url=$(url_of "$1" "$new")
  { sed "s|platform \"[^\"]*\"|platform \"$url\"|" "$new/$2"; printf '%s%s' "$body" "$3"; } >"$app"
  log=$(roc_in "$check_home" deps "$app" 2>&1) || { printf '%s\n' "$log" >&2; die "roc deps of an app on $1 failed"; }
  for want in "$url" "$core_url" "$html_url"; do
    case $log in *"$want"*) ;; *) printf '%s\n' "$log" >&2; die "roc deps of an app on $1 does not name $want" ;; esac
  done
  log=$(roc_in "$check_home" check $ROC_LOWER "$app" 2>&1) || true
  if ! grep -qE '^No errors found|^── 0 errors? and' <<<"$log" || ! clean "$log"; then
    printf '%s\n' "$log" >&2
    die "roc check of an app on $1 failed"
  fi
  echo "ok   $1: roc deps and roc check of an app" >&2
}
check_app roc-boink-web header.roc "$plain"
# The same app with the components, beside html and core.
sed -i "s|^\thtml: |\tui: \"$ui_url\",\n&|" "$stage/check/roc-boink-web.roc"
printf 'import ui.Ui\n\nlabel : View(Model)\nlabel = Html.el("style", [], [Html.text(Ui.css)])\n' >>"$stage/check/roc-boink-web.roc"
log=$(roc_in "$check_home" check $ROC_LOWER "$stage/check/roc-boink-web.roc" 2>&1) || true
grep -qE '^No errors found|^── 0 errors? and' <<<"$log" || { printf '%s\n' "$log" >&2; die "roc check of an app on roc-boink-html-widgets failed"; }
echo "ok   roc-boink-html-widgets: roc check of an app" >&2
# The validation package beside them: an app imports a schema module from it.
sed -i "s|^\tui: |\tvalid: \"$valid_url\",\n&|" "$stage/check/roc-boink-web.roc"
printf 'import valid.Schema\nimport valid.Text\n\ncheck_name = |v| Schema.parse(Text.schema(Text.min_len(Text.new({}), 2)), v)\n' >>"$stage/check/roc-boink-web.roc"
log=$(roc_in "$check_home" check $ROC_LOWER "$stage/check/roc-boink-web.roc" 2>&1) || true
grep -qE '^No errors found|^── 0 errors? and' <<<"$log" || { printf '%s\n' "$log" >&2; die "roc check of an app on roc-boink-valid failed"; }
echo "ok   roc-boink-valid: roc check of an app" >&2
# The Markdown package: an app parses a text with it.
sed -i "s|^\tui: |\tmd: \"$markdown_url\",\n&|" "$stage/check/roc-boink-web.roc"
printf 'import md.Md\n\nmd_blocks = Md.parse("# Hi\\n", Md.default)\n' >>"$stage/check/roc-boink-web.roc"
log=$(roc_in "$check_home" check $ROC_LOWER "$stage/check/roc-boink-web.roc" 2>&1) || true
grep -qE '^No errors found|^── 0 errors? and' <<<"$log" || { printf '%s\n' "$log" >&2; die "roc check of an app on roc-boink-markdown failed"; }
echo "ok   roc-boink-markdown: roc check of an app" >&2
# roc-msgpack beside core: an app that imports MsgPack itself names the URL that core names.
sed -i "s|^\tui: |\tmsgpack: \"$msgpack_url\",\n&|" "$stage/check/roc-boink-web.roc"
printf 'import msgpack.MsgPack\n\nmp_bytes = MsgPack.encode({ n: 5.U8 })\n' >>"$stage/check/roc-boink-web.roc"
log=$(roc_in "$check_home" check $ROC_LOWER "$stage/check/roc-boink-web.roc" 2>&1) || true
grep -qE '^No errors found|^── 0 errors? and' <<<"$log" || { printf '%s\n' "$log" >&2; die "roc check of an app on roc-msgpack failed"; }
echo "ok   roc-msgpack: roc check of an app beside core" >&2
# The adapter: an app that names rocco, and the rocconstein packages by the URLs that rocco names.
if [ -n "$rocco_url" ]; then
  app="$stage/check/rocco.roc"
  { sed "/^\thtml: /r /dev/stdin" "$new/header.roc" <<<"	rocco: \"$rocco_url\",
$rocconstein_deps"
    printf 'import rocco.RoccoFrame\nimport rocco.RoccoGpu\nimport rocco.RoccoInput\nimport rocco.RoccoWorker\n%s%s' "$body" "$plain"; } >"$app"
  log=$(roc_in "$check_home" check $ROC_LOWER "$app" 2>&1) || true
  grep -qE '^No errors found|^── 0 errors? and' <<<"$log" || { printf '%s\n' "$log" >&2; die "roc check of an app on rocco failed"; }
  echo "ok   rocco: roc check of an app" >&2
fi
# A template app (its `main` gives `ops`) names the same URL.
check_app roc-boink-web header.roc "$ops"
(cd "$new" && sha256sum --quiet -c SHA256SUMS) || die "SHA256SUMS does not match"
# The stages of the one web URL: release with roc, check and dev with boink, each against the
# build on the platform's path.
ROC="$roc" BOINK="$boink" scripts/release-stages.sh "$new" "$root/.tmp/release/stages-$version" || die "the stages of roc-boink-web failed (scripts/release-stages.sh)"

mkdir -p "$(dirname "$out")"
rm -rf "$out"
mv "$new" "$out"
echo "Release $version in $out:" >&2
ls -l "$out" >&2
cat "$out/urls.txt"
