#!/usr/bin/env bash
# Bundle the layers of Boink as Roc packages for a release:
#   roc-boink-core                 the core package (layer 2): packages/core
#   roc-boink-html                 the HTML package (layer 3): packages/html
#   roc-boink-html-widgets         the components package: packages/ui (alias `ui`)
#   roc-boink-appkit               the macOS controls package: packages/macos (alias `macos`;
#                                  the macOS SDK names it, scripts/package-macos.sh)
#   roc-boink-web                  the web platform (layer 1): platforms/web with the release
#                                  host
#   roc-boink-web-check            the same platform with the check host and the render law
#                                  check (the debug build of an app; runtime `check: true`),
#                                  and the files of `boink dev` (dev.mjs, dev-client.js, the
#                                  default page)
#   roc-boink-web-templates        roc-boink-web for an app that exposes `ops`, the op list of
#                                  a .boink template (docs/BUILD_FLAVORS.md: axes ops, release)
#   roc-boink-web-templates-check  roc-boink-web-check for such an app (axis ops)
# Apps keep short header aliases (`pf`, `core`, `html`, `ui`): Roc aliases cannot contain `-`.
# The runtime.js of roc-boink-web, roc-boink-web-templates and roc-boink-runtime.js (the file a
# page hosts, for a check build too) has no comments (scripts/strip-js-comments.mjs, SJ1); the
# check platforms keep platforms/web/www/runtime.js as it is, for `boink dev`.
#
# Usage: scripts/release.sh [version] [base_url] [out_dir]   (an empty argument: the default)
#   version   MAJOR.MINOR.PATCH, default 0.0.1
#   base_url  where the bundles will be downloaded from, default
#             https://github.com/Karakatiza666/roc-boink/releases/download/<version>
#   out_dir   default dist/<version>; replaced as a whole, only after every check passed
#
# A bundle file is `<name>-<hash>.tar.zst`. The hash of its content is the name that `roc
# bundle` gives it, and Roc checks it. The rest of the URL is the identity of the package for
# Roc: two packages of one release must have two names, a name is the same in every release,
# and it holds no version (the directory has it). roc-boink-html and the platforms hold the
# URL of roc-boink-core, so core gets its name before they are bundled. Every header of a
# release names core by that one URL (one-core rule), which the script checks.
#
# manifest.json: version, commit (with `-dirty` when the tree has changes), run (GITHUB_RUN_ID),
# roc (the compiler's version), base_url, and for each bundle and the runtime its name, hash
# (bundles), file, url, sha256 and bytes. The SDK scripts take the URLs from it.
#
# At the end it checks the release as an app sees it: an empty home and Roc cache, filled from
# a local server of the new directory, then `roc deps` and `roc check` of apps that name the
# release URLs. Upload the files of out_dir to base_url.
#
# Needs the hosts and boink: run `tools/zig/zig build` first (`zig build release` does it).
. "$(dirname "$0")/roc-env.sh"
set -euo pipefail
shopt -s inherit_errexit
cd "$(dirname "$0")/.."
root=$(pwd)
version=${1:-0.0.1}
base=${2:-https://github.com/Karakatiza666/roc-boink/releases/download/$version}
base=${base%/}
out=${3:-dist/$version}
roc=${ROC:-tools/roc/roc}
roc=$(cd "$(dirname "$roc")" && pwd)/$(basename "$roc")
export TMPDIR=${TMPDIR:-$root/.tmp/tmp}
mkdir -p "$TMPDIR" .tmp/release
. scripts/release-lib.sh

die() { echo "release.sh: $*" >&2; exit 1; }

[[ $version =~ ^[0-9]+\.[0-9]+\.[0-9]+$ ]] || die "the version $version is not MAJOR.MINOR.PATCH"
for h in "" release/; do
  [ -f "platforms/web/targets/${h}wasm32/host.wasm" ] || die "hosts not built: run tools/zig/zig build"
done
# boink makes the platform flavors (`boink flavor`); `zig build release` builds it and sets BOINK.
boink=${BOINK:-zig-out/bin/boink}
[ -x "$boink" ] || die "$boink is missing: run tools/zig/zig build boink"
command -v node >/dev/null || die "no node (it strips the comments of the release runtime.js)"
python3 -I scripts/licenses-check.py || die "the license files do not agree with the tree"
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

# bundle NAME: bundle the staged directory NAME (main.roc first, then every other file in it)
# as NAME-<hash>.tar.zst and print that name. A file joins a bundle when it is copied there.
bundle() {
  local dir="$stage/$1" tmp="$stage/bundle" files list log got
  rm -rf "$tmp"
  mkdir -p "$tmp"
  list=$(cd "$dir" && find . -type f ! -path ./main.roc -printf '%P\n' | LC_ALL=C sort) && [ -n "$list" ] || die "no file list of $1"
  mapfile -t files <<<"$list"
  log=$(cd "$dir" && roc_in "$home" bundle --output-dir "$tmp" --compression 19 main.roc "${files[@]}" 2>&1) || true
  got=("$tmp"/*.tar.zst)
  if [ ${#got[@]} -ne 1 ] || [ ! -f "${got[0]}" ]; then
    printf '%s\n' "$log" >&2
    die "the bundle of $1 failed"
  fi
  mv "${got[0]}" "$new/$1-$(basename "${got[0]}")"
  printf '%s\n' "$1-$(basename "${got[0]}")"
}

# replace FILE OLD NEW: replace the text; fail when it is not there.
replace() {
  python3 -I - "$1" "$2" "$3" <<'PY'
import sys
path, old, new = sys.argv[1:]
s = open(path).read()
if old not in s:
    sys.exit(f"{path}: text not found: {old!r}")
open(path, "w").write(s.replace(old, new))
PY
}

# strip_runtime OUT: platforms/web/www/runtime.js without its comments into OUT, the runtime.js
# of a release (scripts/strip-js-comments.mjs; the check platforms keep the comments).
strip_runtime() {
  node scripts/strip-js-comments.mjs platforms/web/www/runtime.js "$1" || die "the comments of runtime.js were not stripped"
}

# notices DIR: the license files into DIR (a bundle or the release itself): LICENSE,
# THIRD_PARTY_NOTICES.md and licenses/.
notices() {
  cp LICENSE THIRD_PARTY_NOTICES.md "$1/"
  cp -r licenses "$1/"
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

# The macOS controls on layer 3: packages/macos. The macOS SDK makes the same bundle itself
# (scripts/package-macos.sh); scripts/release-check-macos.sh compares the two manifests.
mkdir "$stage/roc-boink-appkit"
cp packages/macos/*.roc "$stage/roc-boink-appkit/"
notices "$stage/roc-boink-appkit"
replace "$stage/roc-boink-appkit/main.roc" 'core: "../core/main.roc"' "core: \"$core_url\""
appkit_file=$(bundle roc-boink-appkit)

# Layer 1: platforms/web, one bundle for each flavor (Roc enters a URL platform only through
# main.roc of its bundle). main.roc is the flavor of `boink flavor`
# (docs/BUILD_FLAVORS.md) with the bundle edits only: no header line, the core URL, the `law`
# package as a module of the platform (so the bundle has no path dependency), and the host in
# targets/wasm32/.
platform() { # NAME AXES
  local dir="$stage/$1" axes=$2 law=check tdir=""
  case ,$axes, in *,release,*) law=release tdir=release/ ;; esac
  mkdir -p "$dir/targets/wasm32" "$dir/www"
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
  # runtime.js: without its comments on a release platform (SJ1); as it is on a check one, with
  # the files of `boink dev` (an app is developed on a check platform; dev.mjs serves that
  # runtime.js).
  if [ $law = release ]; then
    strip_runtime "$dir/www/runtime.js"
  else
    cp platforms/web/www/runtime.js "$dir/www/"
    cp platforms/web/www/{dev.mjs,dev-client.js,index.html} "$dir/www/"
  fi
  # A file for the bundle's root joins here: bundle() takes every file of the directory.
  notices "$dir"
  bundle "$1"
}
web=$(platform roc-boink-web release)
web_check=$(platform roc-boink-web-check "")
web_tpl=$(platform roc-boink-web-templates ops,release)
web_tpl_check=$(platform roc-boink-web-templates-check ops)

# The runtime a page hosts, the release's: without comments, also for a check build's page.
strip_runtime "$new/roc-boink-runtime.js"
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
roc-boink-appkit $base/$appkit_file
roc-boink-web $base/$web
roc-boink-web-check $base/$web_check
roc-boink-web-templates $base/$web_tpl
roc-boink-web-templates-check $base/$web_tpl_check
TXT
cat >"$new/header.roc" <<ROC
# A hand-written app on Boink $version. While developing: roc-boink-web-check (urls.txt).
# The components: ui: "$ui_url"
app [Model, init!, view] {
	pf: platform "$base/$web",
	core: "$core_url",
	html: "$html_url",
}
ROC
cat >"$new/header-templates.roc" <<ROC
# An app with .boink templates on Boink $version. While developing: roc-boink-web-templates-check.
app [Model, init!, view, ops] {
	pf: platform "$base/$web_tpl",
	core: "$core_url",
	html: "$html_url",
}
ROC
# One core: every header of the release (but core's own) names core by its release URL, and no
# header has a path dependency, which would be a second core.
for f in "$stage"/roc-boink-*/main.roc "$new"/header*.roc; do
  ! grep -nE '^[^#]*: (platform )?"\.{1,2}/' "$f" >&2 || die "$f has a path dependency"
  [ "$f" = "$stage/roc-boink-core/main.roc" ] || grep -qF "core: \"$core_url\"" "$f" || die "$f does not name $core_url"
done

commit=$(git rev-parse HEAD 2>/dev/null) || commit=unknown
if [ "$commit" != unknown ]; then
  changes=$(git status --porcelain) || die "git status failed"
  [ -z "$changes" ] || commit+=-dirty
fi
nightly=$("$roc" version) || die "$roc version failed"
[[ $nightly =~ nightly-[0-9a-z-]+ ]] || die "$roc version names no nightly: $nightly"
nightly=${BASH_REMATCH[0]}
python3 -I - "$new" "$version" "$commit" "${GITHUB_RUN_ID:-}" "$nightly" "$base" <<'PY'
import hashlib, json, os, sys
new, version, commit, run, roc, base = sys.argv[1:]
files = []
def add(name, file, url, **more):
    data = open(os.path.join(new, file), "rb").read()
    files.append({"name": name, **more, "file": file, "url": url, "sha256": hashlib.sha256(data).hexdigest(), "bytes": len(data)})
for line in open(os.path.join(new, "urls.txt")):
    name, url = line.split()
    file = url.rsplit("/", 1)[1]
    add(name, file, url, hash=file[len(name) + 1:-len(".tar.zst")])
add("roc-boink-runtime.js", "roc-boink-runtime.js", base + "/roc-boink-runtime.js")
with open(os.path.join(new, "manifest.json"), "w") as f:
    json.dump({"version": version, "commit": commit, "run": run, "roc": roc, "base_url": base, "files": files}, f, indent=2)
    f.write("\n")
PY
(cd "$new" && find . -type f ! -name SHA256SUMS -printf '%P\n' | LC_ALL=C sort | xargs -d '\n' sha256sum >SHA256SUMS)

# The release as an app sees it: an empty home, the bundles from the local server, then apps
# that name the release URLs of the platform, core and html.
check_home="$stage/check-home"
new_home "$check_home"
fetch_all "$check_home" "$stage" "$new"
mkdir "$stage/check"
body='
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
ops='
import core.Template

ops : (U32 -> Ctx(Model)), (U32, View(Model) => {}) -> Template(Model)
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
check_app roc-boink-web header.roc ""
# The same app with the components, beside html and core.
sed -i "s|^\thtml: |\tui: \"$ui_url\",\n&|" "$stage/check/roc-boink-web.roc"
printf 'import ui.Ui\n\nlabel : View(Model)\nlabel = Html.el("style", [], [Html.text(Ui.css)])\n' >>"$stage/check/roc-boink-web.roc"
log=$(roc_in "$check_home" check $ROC_LOWER "$stage/check/roc-boink-web.roc" 2>&1) || true
grep -qE '^No errors found|^── 0 errors? and' <<<"$log" || { printf '%s\n' "$log" >&2; die "roc check of an app on roc-boink-html-widgets failed"; }
echo "ok   roc-boink-html-widgets: roc check of an app" >&2
check_app roc-boink-web-check header.roc ""
check_app roc-boink-web-templates header-templates.roc "$ops"
check_app roc-boink-web-templates-check header-templates.roc "$ops"
# A template platform requires `ops` (with the wrong flavor in the bundle, the checks above pass).
for name in roc-boink-web-templates roc-boink-web-templates-check; do
  if (check_app "$name" header.roc "") >"$stage/check.log" 2>&1; then
    die "an app without ops passes roc check on $name"
  fi
  grep -q 'ops' <(grep -v 'release.sh' "$stage/check.log") || { cat "$stage/check.log" >&2; die "roc check of an app without ops on $name failed for another reason"; }
done
(cd "$new" && sha256sum --quiet -c SHA256SUMS) || die "SHA256SUMS does not match"

mkdir -p "$(dirname "$out")"
rm -rf "$out"
mv "$new" "$out"
echo "Release $version in $out:" >&2
ls -l "$out" >&2
cat "$out/urls.txt"
