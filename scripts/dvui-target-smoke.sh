#!/usr/bin/env bash
# The smoke of the DVUI bundle (roc-boink-dvui-platform) on a target: the dvui-targets workflow
# runs it on ubuntu-24.04-arm (arm64glibc), windows-latest (x64mingw, Git Bash) and macos-15
# (arm64mac, bash 3.2), and the local dry run on x64glibc. From the repository root:
#
#   scripts/dvui-target-smoke.sh URLS WORK [SERVE_DIR]
#
# URLS is a release's urls.txt with roc-boink-dvui-platform, roc-boink-dvui and roc-boink-core.
# WORK is an empty directory for the home, the apps and the logs. SERVE_DIR (a pre-release run):
# the release directory with those bundles, served on 127.0.0.1 and fetched by file name (Roc
# keeps a download by its content hash). Without it Roc downloads the release URLs.
# Environment: ROC (default tools/roc/roc), BOINK (default zig-out/bin/boink).
#
# Steps, each a FAIL line and a nonzero exit when it fails:
# 1. a fresh HOME and Roc cache; the three bundles fetched;
# 2. examples/dvui/counter and todos (.boink) with headers on the URLs, built with
#    `boink build --headless` and run on their scripts (--boink-test);
# 3. examples/dvui/counter_l3 built with `roc build` (the window), run on a script with a click,
#    a screenshot and a close (under xvfb-run on Linux with no DISPLAY); exit check;
# 4. macOS: each executable names libraries of /usr/lib and /System/Library only.
. "$(dirname "$0")/roc-env.sh"
set -uo pipefail
ROOT=$(cd "$(dirname "$0")/.." && pwd)
cd "$ROOT" || exit 2
[ $# -ge 2 ] && [ $# -le 3 ] || { echo "usage: scripts/dvui-target-smoke.sh URLS WORK [SERVE_DIR]" >&2; exit 2; }
urls_file=$1
work=$2
serve=${3:-}
ROC=${ROC:-$ROOT/tools/roc/roc}
BOINK=${BOINK:-$ROOT/zig-out/bin/boink}
os=$(uname -s)
ext=
case $os in MINGW* | MSYS* | CYGWIN*) ext=.exe ;; esac
export TMPDIR=${TMPDIR:-$ROOT/.tmp/tmp}
mkdir -p "$TMPDIR"
fails=0
bad() { echo "[dvui-smoke] FAIL: $*"; fails=$((fails + 1)); }
say() { echo "[dvui-smoke] $*"; }
# limit SECONDS CMD...: macOS has no timeout(1).
limit() {
	if command -v timeout > /dev/null 2>&1; then timeout "$@"; else perl -e 'alarm shift; exec @ARGV or die "exec: $!"' "$@"; fi
}
roc=$ROC
die() { echo "dvui-target-smoke: $*" >&2; exit 2; }
# shellcheck source=scripts/release-lib.sh
. scripts/release-lib.sh

url_of_name() { awk -v n="$1" '$1 == n { print $2 }' "$urls_file"; }
pf_url=$(url_of_name roc-boink-dvui-platform)
dvui_url=$(url_of_name roc-boink-dvui)
core_url=$(url_of_name roc-boink-core)
[ -n "$pf_url" ] && [ -n "$dvui_url" ] && [ -n "$core_url" ] || die "$urls_file has no URL of roc-boink-dvui-platform, roc-boink-dvui and roc-boink-core"
[ -x "$ROC" ] || die "no roc at $ROC"
[ -x "$BOINK" ] || die "no boink at $BOINK"

rm -rf "${work:?}"
mkdir -p "$work/home/.cache" "$work/home/AppData/Local" "$work/home/AppData/Roaming" "$work/apps" "$work/bin" "$work/log"
work=$(cd "$work" && pwd)
home=$work/home
in_home() {
	HOME="$home" XDG_CACHE_HOME="$home/.cache" LOCALAPPDATA="$home/AppData/Local" APPDATA="$home/AppData/Roaming" USERPROFILE="$home" "$@"
}
say "roc $("$ROC" version 2>&1 | head -1); $(uname -sm); a fresh home $home"

serve_pid=
trap '[ -z "$serve_pid" ] || { kill "$serve_pid" && wait "$serve_pid"; } 2> /dev/null || true' EXIT
base=
if [ -n "$serve" ]; then
	serve_dir "$(cd "$serve" && pwd)" "$work/log" || exit 1
	base=http://127.0.0.1:$serve_port
	say "serving $serve on $base"
fi

# fetch_bundle NAME URL platform|package: roc deps of a stub whose header names the bundle.
fetch_bundle() {
	local name=$1 url=$2 kind=$3 dir=$work/fetch-$1 file hash got
	file=${url##*/}
	hash=${file##*-}
	hash=${hash%.tar.zst}
	[ -z "$base" ] || url=$base/$file
	mkdir -p "$dir"
	if [ "$kind" = platform ]; then
		printf 'app [] {\n\tpf: platform "%s",\n}\n' "$url" > "$dir/main.roc"
	else
		printf 'package [] {\n\tdep: "%s",\n}\n' "$url" > "$dir/main.roc"
	fi
	in_home limit 300 "$ROC" deps "$dir/main.roc" > "$work/log/fetch-$name.log" 2>&1
	got=$(find "$home" -type d -name "$hash" | head -1)
	if [ -n "$got" ]; then
		say "fetched $name as a $kind"
	else
		bad "fetch $name ($url) as a $kind; roc deps said:"
		tail -20 "$work/log/fetch-$name.log"
	fi
}
fetch_bundle roc-boink-core "$core_url" package
fetch_bundle roc-boink-dvui "$dvui_url" package
fetch_bundle roc-boink-dvui-platform "$pf_url" platform
[ "$fails" -eq 0 ] || { say "$fails failure(s)"; exit 1; }

# The apps, their headers on the URLs.
swap_headers() { # FILE
	sed -e "s|pf: platform \"[^\"]*\"|pf: platform \"$pf_url\"|" -e "s|core: \"[^\"]*\"|core: \"$core_url\"|" \
		-e "s|dvui: \"[^\"]*\"|dvui: \"$dvui_url\"|" "$1" > "$1.new" && mv "$1.new" "$1"
	grep -q "platform \"$pf_url\"" "$1" || bad "the header of $1 names no platform URL"
}
for app in counter todos; do
	mkdir -p "$work/apps/$app"
	cp examples/dvui/$app/*.roc examples/dvui/$app/*.boink "examples/dvui/$app/$app.txt" "$work/apps/$app/"
	swap_headers "$work/apps/$app/app.roc"
done
mkdir -p "$work/apps/window"
cp examples/dvui/counter_l3/counter.roc "$work/apps/window/"
swap_headers "$work/apps/window/counter.roc"

# built LOG EXE CODE: a build passes when it exits 0, or warns only, and writes the executable.
built() {
	if [ -f "$2" ] && { [ "$3" -eq 0 ] || clean "$(cat "$1")"; }; then
		say "built $(basename "$2"): $(wc -c < "$2" | tr -d ' ') bytes"
		if [ "$os" = Darwin ]; then
			! otool -L "$2" | sed 1d | grep -vE '^[[:space:]]+/(usr/lib|System/Library)/' || bad "$(basename "$2") names a library outside /usr/lib and /System/Library"
		fi
	else
		bad "build of $(basename "$2") (exit $3)"
		tail -25 "$1"
	fi
}
for app in counter todos; do
	exe=$work/bin/$app-headless$ext
	code=0
	(cd "$work/apps/$app" && in_home limit 500 "$BOINK" build --roc="$ROC" --opt=speed --headless --output="$exe" app.roc) > "$work/log/$app.build" 2>&1 || code=$?
	built "$work/log/$app.build" "$exe" "$code"
	[ -f "$exe" ] || continue
	code=0
	(cd "$work/apps/$app" && in_home limit 120 "$exe" --boink-test "$app.txt") > "$work/log/$app.run" 2>&1 || code=$?
	if [ "$code" -eq 0 ] && grep -q "^PASS $app.txt" "$work/log/$app.run"; then
		say "ok $app headless: --boink-test $app.txt"
	else
		bad "$app headless: --boink-test $app.txt (exit $code)"
		tail -20 "$work/log/$app.run"
	fi
done

exe=$work/bin/counter-window$ext
code=0
(cd "$work/apps/window" && in_home limit 500 "$ROC" build $ROC_LOWER --opt=speed --output="$exe" counter.roc) > "$work/log/window.build" 2>&1 || code=$?
built "$work/log/window.build" "$exe" "$code"
if [ -f "$exe" ]; then
	# The script and the screenshot are relative: a Git Bash path is not one to a Windows executable.
	printf 'expect text label "0"\nclick button#inc\nexpect text label "1"\nscreenshot "counter.png"\nclose\n' > "$work/apps/window/counter.in"
	wrap=()
	[ "$os" != Linux ] || [ -n "${DISPLAY:-}" ] || [ -n "${WAYLAND_DISPLAY:-}" ] || wrap=(xvfb-run -a)
	code=0
	(cd "$work/apps/window" && in_home limit 120 env BOINK_CHECK=1 BOINK_LOG=0 ${wrap[@]+"${wrap[@]}"} "$exe" --input counter.in) > "$work/log/window.run" 2>&1 || code=$?
	cat "$work/log/window.run"
	if [ "$code" -eq 0 ] && grep -q '^\[host\] exit check: code 0 ' "$work/log/window.run" && ! grep -q 'exit check FAILED' "$work/log/window.run" && [ -s "$work/apps/window/counter.png" ]; then
		say "ok counter window: a click, a screenshot, the exit check"
	else
		bad "counter window (exit $code)"
	fi
fi

if [ "$fails" -ne 0 ]; then
	say "$fails failure(s)"
	exit 1
fi
say "all passed: roc-boink-dvui-platform ($pf_url) on $(uname -sm)"
