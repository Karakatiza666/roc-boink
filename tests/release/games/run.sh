#!/usr/bin/env bash
# A user who has no checkout makes games (X4): the steps of the README of rocconstein in an empty
# folder, then its examples dots and cove, with roc, boink and the URLs of a release only.
#
# | Part | What it does |
# | --- | --- |
# | first | the README's section "Your first game", its blocks as they are (steps.py), then plays the game from another folder on the web, Blitz and DVUI |
# | dots, cove | the same for the example. Its header is the header of the release for that platform |
# | page | cove on a page that has only the single browser files of the release (after the part cove) |
# | markdown | examples/docs_md, for the plugin that a game does not use |
# | rocl | `roc install rocl URL`, then the program |
# | faults | the messages for a missing part, for no network and for another Roc (after the part first) |
#
# In each part no file of the build and of the result may have the path of this checkout, and the
# result must have its license files. Two things are not as for a user, because the release is not
# published: the bundles are in the Roc cache by their hash, and `curl` gets the other files from a
# local copy.
#
# Usage: tests/release/games/run.sh RELEASE_DIR ENGINE_DIR WORK [PART...]
#   RELEASE_DIR  a release of roc-boink with the bundles of x86_64 Linux (scripts/release-platforms.sh games)
#   ENGINE_DIR   the release of rocconstein that it names (urls.txt and the bundles)
# ROC: the roc (default tools/roc/roc). OTHER_ROC: a roc of another nightly, for the part faults.
. "$(dirname "$0")/../../../scripts/roc-env.sh"
set -euo pipefail
shopt -s inherit_errexit
root=$(cd "$(dirname "$0")/../../.." && pwd)
cd "$root"
[ $# -ge 3 ] && [ -f "$1/urls.txt" ] && [ -f "$2/urls.txt" ] || { echo "usage: run.sh RELEASE_DIR ENGINE_DIR WORK [PART...]" >&2; exit 2; }
rel=$(cd "$1" && pwd) engine=$(cd "$2" && pwd) w=$3
shift 3
[ $# -gt 0 ] || set -- first dots cove page markdown rocl faults
roc=$(realpath "${ROC:-tools/roc/roc}")
examples=.tmp/rocconstein
. scripts/release-lib.sh
die() { echo "games: $*" >&2; exit 1; }
fails=0
ok() { echo "PASS games: $*"; }
bad() { echo "FAIL games: $*"; fails=$((fails + 1)); }

rm -rf "$w"
mkdir -p "$w"/{home/bin,serve,net,work,played}
w=$(cd "$w" && pwd)
home=$w/home new=$w/serve/files stage=$w/serve
serve_pid=
trap '[ -z "$serve_pid" ] || kill "$serve_pid" 2>/dev/null || true' EXIT
trap 'exit 143' TERM
version=$(python3 -I -c 'import json, sys; print(json.load(open(sys.argv[1]))["version"])' "$rel/manifest.json")

# The two programs of the user. A link to roc would give the build the path of the checkout.
ln "$roc" "$home/bin/roc" 2>/dev/null || cp "$roc" "$home/bin/roc"
mkdir "$home/boink"
tar -xzf "$rel/boink-$version-x86_64-linux.tar.gz" -C "$home/boink"
# `curl`, which boink runs too, gets a file of the release or of the example from a local server.
cat >"$home/bin/curl" <<SH
#!/bin/bash
args=()
for a; do
  case \$a in
  https://github.com/Karakatiza666/roc-boink/releases/download/$version/*) a=\$(cat "$w/port")/release/\${a##*/} ;;
  https://raw.githubusercontent.com/Karakatiza666/rocconstein/main/*) a=\$(cat "$w/port")/raw/\${a#*/main/} ;;
  https://*) echo "curl: \$a is not a file of this release" >&2; exit 22 ;;
  esac
  args+=("\$a")
done
# boink allows https only.
exec /usr/bin/curl "\${args[@]}" --proto =http
SH
chmod +x "$home/bin/curl"
cp -r "$rel" "$w/net/release"
mkdir -p "$w/net/raw/examples/cove/art"
cp -r "$examples/examples/cove/art/sounds" "$w/net/raw/examples/cove/art/"

# An empty Roc cache, then the bundles by their hash.
RELEASE_NO_SEED=1 new_home "$home/cache"
mv "$home/cache/.cache" "$home/.cache" && rmdir "$home/cache"
cp -r "$rel" "$new"
serve_dir "$new" "$stage"
rocconstein_fetch "$home" "$engine/urls.txt"
fetch_all "$home" "$stage" "$rel"
kill "$serve_pid" && serve_pid=
rm -r "$new"
serve_dir "$w/net" "$stage"
echo "http://127.0.0.1:$serve_port" >"$w/port"

# user [NAME=VALUE...] COMMAND...: a command as the user runs it, with nothing of this shell.
user() { env -i PATH="$home/bin:$home/boink/bin:/usr/bin:/bin" HOME="$home" LANG=C.UTF-8 "$@"; }

# no_checkout NAME FOLDER...: no file of the folders has a path of this checkout or of rocconstein's.
# The folder of this test is in the checkout, so its paths do not count.
no_checkout() {
  local name=$1 found
  shift
  found=$(grep -raoE -e "($root|$(realpath "$examples"))/[[:graph:]]{0,99}" "$@" | grep -vF ":$w/" || true)
  if [ -z "$found" ]; then ok "$name: no path of a checkout"; else bad "$name: paths of a checkout: $(head -n 5 <<<"$found")"; fi
}

# licensed NAME FOLDER FILE...: the folder of a program has the license texts of its libraries.
licensed() {
  local name=$1 dir=$2 f lost=
  shift 2
  for f in "$@"; do [ -s "$dir/$f" ] || lost+=" $f"; done
  if [ -z "$lost" ]; then ok "$name: the license files are beside the program"; else bad "$name: no$lost in $(ls "$dir" | tr '\n' ' ')"; fi
}

# away FROM NAME: the result in another folder, and FROM is gone. Prints the new folder.
away() { mv "$1" "$w/played/$2" && echo "$w/played/$2"; }

# The GPU of the desktop programs: SwiftShader, which comes with the Chromium of the tests.
icd=$(ls "$root"/tools/ms-playwright/chromium_headless_shell-*/chrome-headless-shell-linux64/vk_swiftshader_icd.json | head -n 1)
play() { # WHAT NAME PROGRAM ARG...: run the program from /, and show its end on a failure
  local what=$1 log=$w/$2.log code=0
  shift 2
  (cd / && env -i PATH=/usr/bin:/bin HOME="$home" VK_ICD_FILENAMES="$icd" BOINK_GPU_FALLBACK=1 SDL_VIDEO_DRIVER=offscreen SDL_AUDIO_DRIVER=dummy timeout -k 5 280 "$@") >"$log" 2>&1 || code=$?
  if [ $code = 0 ] && ! grep -q '^FAIL\|^fail' "$log"; then ok "$what"; else bad "$what: exit $code"; tail -n 25 "$log"; fi
}
play_web() { # NAME SITE
  local code=0
  PLAYWRIGHT_BROWSERS_PATH=$root/tools/ms-playwright timeout 580 tools/node/bin/node tests/release/games/web.mjs "$1" "$2" "$w/$1.ppm" >"$w/$1-web.log" || code=$?
  grep -v '^FILE ' "$w/$1-web.log" || true
  [ $code = 0 ] || fails=$((fails + 1))
}
play_desktop() { # GAME BLITZ_FOLDER DVUI_FOLDER
  licensed "$1 on Blitz" "$2" boink-packs.md boink-audio.md boink-opus.md
  licensed "$1 on DVUI" "$3" boink-packs.md boink-audio.md boink-opus.md wgpu-native.md
  play "$1: Blitz plays it from another folder" "$1-blitz" "$2/$1" --boink-ui "$root/tests/release/games/$1-blitz.txt"
  sed "s#@OUT@#$w#" "tests/release/games/$1-dvui.txt" >"$w/$1-dvui.txt"
  play "$1: DVUI shows it from another folder" "$1-dvui" "$3/$1" --input "$w/$1-dvui.txt"
  # A program that ends early passes too, so the picture is the proof that the script ran.
  python3 -I tests/release/games/colours.py "$w/$1-dvui.png" || fails=$((fails + 1))
}

# only_dev FOLDER: the program of `boink dev` has the texts of packages/live and of the reload of asset
# packs, and the site of `boink build` has none of them.
only_dev() {
  local dev site text bad=
  dev=$1/.boink/app/web/app.wasm
  site=$(ls "$1"/dist/_boink/app.*.wasm)
  for text in live.rows Yard.rows 'the new assets do not fit'; do
    grep -qaF "$text" "$dev" || bad+=" the program of boink dev has no \"$text\"."
    ! grep -qaF "$text" "$site" || bad+=" the site has \"$text\"."
  done
  if [ -z "$bad" ]; then ok "first: the site has nothing of boink dev"; else bad "first:$bad"; fi
}

part_first() {
  local bundle bare=
  for bundle in "$rel"/*.tar.zst "$rel"/*.tar.gz "$engine"/*.tar.zst; do
    tar -tf "$bundle" | grep -cE '^(\./)?LICENSE$' >/dev/null || bare+=" $(basename "$bundle")"
  done
  if [ -z "$bare" ]; then ok "first: each bundle has LICENSE"; else bad "first: no LICENSE in$bare"; fi
  python3 -I tests/release/games/steps.py "$examples/README.md" "Your first game" >"$w/steps.sh"
  # `boink dev` runs until the user stops it.
  sed -i 's/^boink dev app.roc$/boink dev --max-seconds=240 app.roc >..\/dev.log 2>\&1 \& dev=$!; "$DEV_CHECK" "$PWD" \&\& code=0 || code=1; kill $dev; wait $dev || true; [ $code = 0 ]/' "$w/steps.sh"
  cat >"$w/dev-check" <<SH
#!/bin/sh
PLAYWRIGHT_BROWSERS_PATH=$root/tools/ms-playwright exec $root/tools/node/bin/node $root/tests/release/games/dev.mjs "\$1" "\$1/../dev.log"
SH
  chmod +x "$w/dev-check"
  mkdir "$w/work/first"
  if (cd "$w/work/first" && user DEV_CHECK="$w/dev-check" bash "$w/steps.sh") >"$w/first.log" 2>&1; then
    ok "first: the steps of the README run"
    grep '^PASS' "$w/first.log"
  else
    bad "first: the steps of the README"
    tail -n 40 "$w/first.log" "$w/work/first/dev.log"
    return 0
  fi
  no_checkout first "$w/work/first"
  only_dev "$w/work/first/coins"
  play_web coins "$(away "$w/work/first/coins/dist" coins-web)"
  play_desktop coins "$(away "$w/work/first/coins-blitz" coins-blitz)" "$(away "$w/work/first/coins-dvui" coins-dvui)"
}

# example GAME: an example of rocconstein with the headers of the release, on each platform.
example() {
  local game=$1 dir=$w/work/$1/$1 name
  mkdir -p "$dir"
  cp -r "$examples/examples/$game/." "$dir/"
  # The page of the phone app has elements that these platforms do not have.
  rm -rf "$dir/.boink" "$dir/dist" "$dir/Phone.boink" "$dir/android.roc"
  for name in app:game blitz:game-blitz dvui:game-dvui; do
    { cat "$w/net/release/header-${name#*:}.roc"; sed '1,/^}/d' "$examples/examples/$game/app.roc"; } >"$dir/${name%:*}.roc"
  done
  # DVUI has its own elements and attributes.
  sed -i -E \
    -e 's/"main"/"window"/' \
    -e "/^\t\t\"window\",/{n;s/\\[\\]/[attr(\"title\", \"$game\"), attr(\"size\", \"640 480\")]/}" \
    -e 's/"nav"/"column"/; s/el\("div"/el("column"/g; s/el\("(h1|p)"/el("label"/g' \
    -e 's/attr\("style", "[^"]*"\)/attr("css", "width: 640px; height: 360px")/; s/(, )?attr\("(tabindex|autofocus)", "0?"\)//g' \
    -e 's/\[class_of\(.*else "menu"\)\]/[]/; s/attr\("lang", code\), attr_of\(.*"false"\), //; s/^language = \|code, name, it\|/language = |code, name, _|/' "$dir/dvui.roc"
  { cat "$w/net/release/header-build.roc"; sed '1,/^}/d' "$examples/examples/$game/Build.roc"; } >"$dir/Build.roc"
  mkdir "$w/work/$game/$game"-{blitz,dvui}
  if (cd "$dir" && user boink build app.roc && user boink build --output="../$game-blitz/$game" blitz.roc && user boink build --output="../$game-dvui/$game" dvui.roc) >"$w/$game.log" 2>&1; then
    ok "$game: builds for the web, Blitz and DVUI"
  else
    bad "$game: boink build"
    tail -n 40 "$w/$game.log"
    return 0
  fi
  no_checkout "$game" "$w/work/$game"
  play_web "$game" "$(away "$dir/dist" "$game-web")"
  play_desktop "$game" "$(away "$w/work/$game/$game-blitz" "$game-blitz")" "$(away "$w/work/$game/$game-dvui" "$game-dvui")"
}
part_dots() { example dots; }
part_cove() { example cove; }

# single_page GAME FOLDER: the game on a page of its own, with the single browser files of the release.
single_page() {
  local site=$w/played/$1-web f name addons=
  [ -d "$site" ] || die "$1 was not built for the web"
  shift
  mkdir "$1"
  cp -r "$site/assets" "$1/"
  cp "$site"/_boink/app.*.wasm "$1/app.wasm"
  for f in "$w"/net/release/roc-boink-*.{js,wasm}; do
    cp "$f" "$1/"
    name=$(basename "$f" .js)
    name=${name#roc-boink-}
    case $name in runtime | *.*) ;; *) addons+=" $name: () => import('./roc-boink-$name.js')," ;; esac
  done
  cat >"$1/index.html" <<HTML
<!DOCTYPE html>
<div id="app"></div>
<script type="module">
import { mount } from './roc-boink-runtime.js';
await mount({ wasm: 'app.wasm', root: document.getElementById('app'), flags: '', check: false, addons: {$addons } });
</script>
HTML
}
part_page() {
  single_page cove "$w/played/page"
  # Without WebCodecs the page needs each of the files.
  WEBCODECS=0 play_web cove "$w/played/page"
}

part_markdown() {
  local dir=$w/work/markdown
  cp -r examples/docs_md "$dir"
  rm -rf "$dir/.boink" "$dir/dist"
  { cat "$w/net/release/header.roc"; sed '1,/^}/d' examples/docs_md/app.roc; } >"$dir/app.roc"
  { cat "$w/net/release/header-build.roc"; sed '1,/^}/d; s/^import md\./import markdown./' examples/docs_md/Build.roc; } >"$dir/Build.roc"
  if (cd "$dir" && user boink build app.roc) >"$w/markdown.log" 2>&1; then ok "markdown: a site with .md pages builds"; else bad "markdown: boink build"; tail -n 40 "$w/markdown.log"; fi
  no_checkout markdown "$dir"
}

part_rocl() {
  local url tree
  url=http://127.0.0.1:$serve_port/release/$(cd "$w/net/release" && ls rocl-*.tar.zst)
  # Roc ends with code 2 when it only warns.
  user roc install rocl "$url" >"$w/rocl.log" 2>&1 || [ $? = 2 ] || { bad "rocl: roc install"; tail -n 20 "$w/rocl.log"; }
  tree=$(user roc run rocl tree "$root/tests/rocl/arena/Arena.rocl" 2>&1) || true
  if [[ $tree == *"hunter = Thing.prop("* ]]; then ok "rocl: roc install, then roc run rocl tree"; else bad "rocl: roc run rocl tree gives: $tree"; fi
}

# says WHAT TEXT COMMAND...: the command fails, and its output has TEXT.
says() {
  local what=$1 want=$2 out code=0
  shift 2
  out=$("$@" 2>&1) || code=$?
  if [ $code != 0 ] && grep -qF -e "$want" <<<"$out"; then ok "$what: $(grep -F -m 1 -e "$want" <<<"$out")"; else bad "$what: exit $code, and no \"$want\" in:"; tail -n 20 <<<"$out"; fi
}
part_faults() {
  local dir=$w/work/faults
  [ -d "$w/work/first/coins" ] && [ -d "$w/played/coins-blitz" ] || die "the part faults needs the part first before it"
  cp -r "$w/work/first/coins" "$dir"
  rm -rf "$dir/.boink" "$home/.cache/boink"
  cd "$dir"
  says "faults: a sound and no network" "boink-sound" user BOINK_RELEASE_BASE=http://127.0.0.1:1/ boink build app.roc
  [ -z "${OTHER_ROC:-}" ] || says "faults: another Roc" "$(tr -d ' \n' <"$root/.roc-version")" user boink build --roc="$(realpath "$OTHER_ROC")" app.roc
  cd "$root"
  cp -r "$w/played/coins-blitz" "$w/played/no-media"
  rm "$w/played/no-media/libboink_media.so"
  says "faults: Blitz without libboink_media.so" "no libboink_media beside the program" env -i HOME="$home" VK_ICD_FILENAMES="$icd" timeout 200 "$w/played/no-media/coins" --boink-ui "$root/tests/release/games/coins-blitz.txt"
  single_page coins "$w/played/page-no-packs"
  rm "$w/played/page-no-packs/roc-boink-packs.decode.wasm"
  says "faults: a page without packs.decode.wasm" "packs.decode.wasm" env PLAYWRIGHT_BROWSERS_PATH="$root/tools/ms-playwright" WAIT_MS=20000 tools/node/bin/node tests/release/games/web.mjs coins "$w/played/page-no-packs"
}

for part; do
  case $part in first | dots | cove | page | markdown | rocl | faults) "part_$part" ;; *) die "no part $part" ;; esac
done
[ $fails = 0 ] || die "$fails failed (work in $w)"
echo "games: pass"
