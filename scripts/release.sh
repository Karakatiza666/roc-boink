#!/usr/bin/env bash
# Bundle the three layers as Roc packages for a release. Release names (the
# keys of urls.txt; the bundle files themselves are named by content hash):
#   boink               the core package (layer 2): packages/core
#   boink-html          the HTML package (layer 3): packages/html,
#                             depends on boink
#   boink-signals       the block platform (layer 1): platforms/web
#                             with the release host, depends on boink
#   boink-signals-check the same platform with the check host and the
#                             render law check (the debug build of an app;
#                             www/runtime.js with `check: true`)
#   boink-signals-gates, boink-signals-gates-check
#                             the same two with the gate engine in the host,
#                             for apps with `Html.each_eq`/`focus_eq` (the
#                             hosts without it compile a gate as its child;
#                             docs/gpu/DESIGN.md "Batch 1: size and copy follow-up")
# Apps keep short header aliases (`pf`, `core`, `html`): Roc aliases cannot
# contain `-`.
#
# Usage: scripts/release.sh [version] [base_url] [out_dir]
#   version   default 0.0.1
#   base_url  where the bundles will be downloaded from, default
#             https://github.com/Karakatiza666/roc-shpadoinkle/releases/download/<version>
#             (http://localhost:<port> for a local test)
#   out_dir   default dist/<version>
#
# A bundle file is named by the hash of its content, and boink-html and the
# platform hold the URL of boink. So boink is bundled first, and
# boink-html and the platform get its URL before they are bundled. Upload every file of out_dir to base_url.
#
# Needs the hosts and boink: run `tools/zig/zig build` first (`zig build release` does it).
# Run from the repo root.
set -euo pipefail
version=${1:-0.0.1}
base=${2:-https://github.com/Karakatiza666/roc-shpadoinkle/releases/download/$version}
base=${base%/}
out=${3:-dist/$version}
roc=${ROC:-tools/roc/roc}
root=$(pwd)
stage="$root/.tmp/release/$version"

for h in "" release/ gates/ gates-release/; do
  [ -f "platforms/web/targets/${h}wasm32/host.wasm" ] || { echo "hosts not built: run tools/zig/zig build" >&2; exit 1; }
done
roc=$(cd "$(dirname "$roc")" && pwd)/$(basename "$roc")
# boink makes the platform flavors (`boink flavor`); `zig build release` builds it and sets BOINK.
boink=${BOINK:-zig-out/bin/boink}
[ -x "$boink" ] || { echo "$boink is missing: run tools/zig/zig build boink" >&2; exit 1; }
rm -rf "$stage" "$out"
mkdir -p "$stage" "$out"
out=$(cd "$out" && pwd)

# `roc bundle` downloads the URL dependencies of a package to check them, and
# boink is not uploaded yet. Roc keeps downloads by content hash, so it is
# fetched one time from a local server; then its final URL finds it in the cache.
port=${RELEASE_PORT:-8799}
(cd "$out" && exec python3 -m http.server "$port" --bind 127.0.0.1 >/dev/null 2>&1) &
server=$!
trap 'kill $server 2>/dev/null || true' EXIT
for _ in $(seq 50); do curl -s -o /dev/null "http://localhost:$port/" && break; sleep 0.1; done
curl -s -o /dev/null "http://localhost:$port/" || { echo "local server on port $port did not start" >&2; exit 1; }

# Bundle the files of directory $1 (main.roc first); print the file name of the bundle.
bundle() {
  local dir=$1
  shift
  local before after name log
  before=$(ls "$out")
  log=$(cd "$dir" && "$roc" bundle --output-dir "$out" --compression 19 main.roc "$@" 2>&1) || true
  after=$(ls "$out")
  name=$(comm -13 <(printf '%s\n' "$before") <(printf '%s\n' "$after") | grep '\.tar\.zst$' || true)
  if [ -z "$name" ] || [ "$(printf '%s\n' "$name" | wc -l)" -ne 1 ]; then
    printf '%s\n' "$log" >&2
    echo "bundle of $dir failed" >&2
    exit 1
  fi
  printf '%s\n' "$name"
}

# Put bundle $1 into the Roc cache through the local server.
prime() {
  local dir="$stage/prime" log
  mkdir -p "$dir"
  printf 'package [] {\n\tdep: "http://localhost:%s/%s",\n}\n' "$port" "$1" > "$dir/main.roc"
  log=$("$roc" check "$dir/main.roc" 2>&1) || true
  printf '%s\n' "$log" | grep -q 'No errors found' || { printf '%s\n' "$log" >&2; echo "cannot fetch $1 from the local server" >&2; exit 1; }
}

# Replace the text $2 by $3 in file $1; fail when $2 is not there.
replace() {
  python3 -I - "$1" "$2" "$3" <<'EOF'
import sys
path, old, new = sys.argv[1:]
s = open(path).read()
if old not in s:
    sys.exit(f"{path}: text not found: {old!r}")
open(path, "w").write(s.replace(old, new))
EOF
}

# Layer 2: boink (packages/core).
mkdir -p "$stage/boink"
cp packages/core/*.roc "$stage/boink/"
core_name=$(bundle "$stage/boink" $(cd packages/core && ls *.roc | grep -v '^main\.roc$'))
prime "$core_name"
core_url="$base/$core_name"

# Layer 3: boink-html (packages/html).
mkdir -p "$stage/boink-html"
cp packages/html/*.roc "$stage/boink-html/"
replace "$stage/boink-html/main.roc" 'core: "../core/main.roc"' "core: \"$core_url\""
html_url="$base/$(bundle "$stage/boink-html" Html.roc)"

# Layer 1: boink-signals (platforms/web), four flavors: release or
# check host, each without and with the gate engine. main.roc of each is the platform
# flavor of `boink flavor` (docs/BUILD_FLAVORS.md: axes gates and release) with the bundle
# edits only: no header line, the core URL, the `law` package as a module of the platform
# (so the bundle has no path dependency), and the host in targets/wasm32/.
platform() {
  local flavor=$1 dir="$stage/$1" axes="" law=check tdir=""
  case $flavor in *-gates*) axes=gates ;; esac
  case $flavor in *-check) ;; *) axes=${axes:+$axes,}release; law=release ;; esac
  case $axes in gates) tdir=gates/ ;; release) tdir=release/ ;; gates,release) tdir=gates-release/ ;; esac
  mkdir -p "$dir/targets/wasm32" "$dir/www"
  cp platforms/web/Host.roc platforms/web/Task.roc platforms/web/WebSocket.roc "$dir/"
  if [ -n "$axes" ]; then
    "$boink" flavor --platform=web --axes="$axes" platforms/web/main.roc | tail -n +2 > "$dir/main.roc"
    replace "$dir/main.roc" "inputs_dir: \"targets/$tdir\"" 'inputs_dir: "targets/"'
  else
    cp platforms/web/main.roc "$dir/main.roc"
  fi
  cp platforms/web/www/runtime.js "$dir/www/"
  replace "$dir/main.roc" 'core: "../../packages/core/main.roc"' "core: \"$core_url\""
  replace "$dir/main.roc" "		# The static render for the render law check. A release build replaces
		# it with ./law/release/main.roc (scripts/roc-build-app.sh).
		law: \"./law/$law/main.roc\",
" ''
  replace "$dir/main.roc" 'import law.Law' 'import Law'
  cp "platforms/web/targets/${tdir}wasm32/host.wasm" "$dir/targets/wasm32/"
  cp "platforms/web/law/$law/Law.roc" "$dir/"
  local name
  name=$(bundle "$dir" Host.roc Task.roc WebSocket.roc Law.roc targets/wasm32/host.wasm www/runtime.js)
  printf '%s/%s\n' "$base" "$name"
}
platform_url=$(platform boink-signals)
check_url=$(platform boink-signals-check)
gates_url=$(platform boink-signals-gates)
gates_check_url=$(platform boink-signals-gates-check)

cp platforms/web/www/runtime.js "$out/runtime.js"
cat > "$out/urls.txt" <<EOF
boink-signals $platform_url
boink-signals-check $check_url
boink-signals-gates $gates_url
boink-signals-gates-check $gates_check_url
boink $core_url
boink-html $html_url
EOF
cat > "$out/header.roc" <<EOF
app [Model, init!, view] {
	# boink-signals (or boink-signals-check while developing; the
	# -gates flavors for an app with each_eq/focus_eq), boink and
	# boink-html $version
	pf: platform "$platform_url",
	core: "$core_url",
	html: "$html_url",
}
EOF
echo "Release $version in $out:" >&2
ls -l "$out" >&2
cat "$out/urls.txt"
