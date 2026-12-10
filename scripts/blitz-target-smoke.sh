#!/usr/bin/env bash
# The smoke of the one Blitz URL bundle (roc-boink-blitz) on a target: the blitz-targets
# workflow runs it on ubuntu-24.04-arm (arm64glibc) and windows-latest (x64mingw, Git Bash),
# and the local dry run on x64glibc. From the repository root:
#
#   scripts/blitz-target-smoke.sh URLS WORK [SERVE_DIR]
#
# URLS is a release's urls.txt (`name url` lines) with roc-boink-blitz, roc-boink-core and
# roc-boink-html. WORK is an empty directory for the home, the apps and the logs.
# SERVE_DIR (a pre-release run): the release directory with those bundles. It is served on
# 127.0.0.1 (release-lib.sh serve_dir) and each bundle is fetched from there by its file
# name; Roc keeps a download by its content hash, so the apps, which name the release URLs,
# find it in the cache. On Linux that is release-lib.sh fetch_all (every bundle of
# SERVE_DIR/urls.txt, each as the kind SERVE_DIR/manifest.json gives it); on Windows, where
# the Roc cache is not at HOME/.cache/roc, this script's own fetch of the three bundles.
# Without SERVE_DIR, Roc downloads the release URLs.
#
# Environment: ROC (default tools/roc/roc), BOINK (the template compiler, default
# zig-out/bin/boink), NM (default nm; llvm-nm on Windows).
#
# Steps, each a FAIL line and a nonzero exit when it fails:
# 1. a fresh HOME and Roc cache (XDG_CACHE_HOME, and on Windows LOCALAPPDATA, APPDATA and
#    USERPROFILE too); the bundle is fetched as the app's PLATFORM (a platform may expand to
#    512 MiB, a package to 10 MiB: the bundle is over the package limit), core and html as
#    packages;
# 2. copies of examples/blitz/counter.roc and examples/blitz/todomvc_tpl whose headers name
#    the URLs (as release.sh check_app swaps headers), built with `roc build --opt=speed` and
#    `boink build` (todomvc_tpl has .boink templates);
# 3. both run headless under --boink-check with --boink-ui: counter with
#    tests/blitz/sets/counter_smoke.txt, todomvc_tpl with tests/blitz/sets/todomvc.txt
#    (timeout 120 each, as package-blitz.sh's release smoke); exit 0 and no FAIL line. With
#    ALLOC_RECORD=1 the `allocs` lines of todomvc.txt only print: tests/blitz/alloc_limits.txt
#    holds x64 measurements, and the allocation gate stays on x64 (blitz-release-smoke). This
#    smoke proves link, run and dev-free;
# 4. the dev-free test of FL1b F3 (package-blitz.sh dev_free) on each executable: no
#    devimpl, dev_swap, devSwap, devDeinit or roc_dev symbol ($NM), no "dev: " text; when $NM
#    lists no symbol (a PE without a symbol table), the text test alone. The size
#    limits of tests/blitz/release-sizes.txt are x64glibc sizes, so they are not checked here.
. "$(dirname "$0")/roc-env.sh"
set -uo pipefail
ROOT=$(cd "$(dirname "$0")/.." && pwd)
cd "$ROOT" || exit 2
[ $# -ge 2 ] && [ $# -le 3 ] || { echo "usage: scripts/blitz-target-smoke.sh URLS WORK [SERVE_DIR]" >&2; exit 2; }
urls_file=$1
work=$2
serve=${3:-}
ROC=${ROC:-$ROOT/tools/roc/roc}
BOINK=${BOINK:-$ROOT/zig-out/bin/boink}
NM=${NM:-nm}
case $(uname -s) in MINGW* | MSYS* | CYGWIN*) exe_ext=.exe ;; *) exe_ext= ;; esac
fails=0
bad() { echo "[target-smoke] FAIL: $*"; fails=$((fails + 1)); }
say() { echo "[target-smoke] $*"; }
# serve_dir (and the `roc` that release-lib.sh's functions use).
roc=$ROC
# shellcheck source=scripts/release-lib.sh
. scripts/release-lib.sh

url_of_name() { awk -v n="$1" '$1 == n { print $2 }' "$urls_file"; }
pf_url=$(url_of_name roc-boink-blitz)
core_url=$(url_of_name roc-boink-core)
html_url=$(url_of_name roc-boink-html)
for v in pf_url core_url html_url; do
	[ -n "${!v}" ] || { echo "blitz-target-smoke: $urls_file has no ${v%_url} URL (roc-boink-blitz, roc-boink-core, roc-boink-html)" >&2; exit 2; }
done
[ -x "$ROC" ] || { echo "blitz-target-smoke: no roc at $ROC" >&2; exit 2; }
[ -x "$BOINK" ] || { echo "blitz-target-smoke: no boink at $BOINK" >&2; exit 2; }

rm -rf "${work:?}"
mkdir -p "$work/home/.cache" "$work/apps" "$work/bin" "$work/log"
work=$(cd "$work" && pwd)
home=$work/home
# The fresh home: every variable a Roc cache location may come from points into it.
in_home() {
	HOME="$home" XDG_CACHE_HOME="$home/.cache" LOCALAPPDATA="$home/AppData/Local" APPDATA="$home/AppData/Roaming" USERPROFILE="$home" "$@"
}
mkdir -p "$home/AppData/Local" "$home/AppData/Roaming"
say "roc $("$ROC" version 2>&1 | head -1); $(uname -sm); a fresh home $home"

serve_pid=
trap '[ -z "$serve_pid" ] || { kill "$serve_pid" && wait "$serve_pid"; } 2> /dev/null || true' EXIT
base=
if [ -n "$serve" ]; then
	serve_dir "$(cd "$serve" && pwd)" "$work/log" || exit 1
	base=http://127.0.0.1:$serve_port
	say "serving $serve on $base"
fi

# fetch NAME URL platform|package: roc deps of a stub whose header names the bundle (its local
# copy when serving) as that kind; the bundle's hash directory must then be in the cache.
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
	in_home "$ROC" deps "$dir/main.roc" > "$work/log/fetch-$name.log" 2>&1
	got=$(find "$home" -type d -name "$hash" -print -quit)
	if [ -n "$got" ]; then
		say "fetched $name as a $kind: ${got#"$home"/} ($(du -sk "$got" | cut -f1) KiB expanded)"
	else
		bad "fetch $name ($url) as a $kind; roc deps said:"
		sed 's/^/  /' "$work/log/fetch-$name.log" | tail -20
		[ -z "$base" ] || sed 's/^/  server: /' "$work/log/server.log" | tail -10
	fi
}
if [ -n "$serve" ] && [ -z "$exe_ext" ]; then
	if fetch_all "$home" "$work/log" "$serve"; then
		say "fetched every bundle of $serve/urls.txt as its manifest kind (release-lib.sh fetch_all; roc-boink-blitz: $(python3 -I -c 'import json, sys; print([f["kind"] for f in json.load(open(sys.argv[1]))["files"] if f["name"] == "roc-boink-blitz"][0])' "$serve/manifest.json"))"
	else
		bad "release-lib.sh fetch_all of $serve"
	fi
else
	fetch_bundle roc-boink-core "$core_url" package
	fetch_bundle roc-boink-html "$html_url" package
	fetch_bundle roc-boink-blitz "$pf_url" platform
fi
[ "$fails" -eq 0 ] || { say "$fails failure(s)"; exit 1; }

# The apps, their headers on the URLs.
swap_headers() { # FILE
	sed -i -e "s|^\(\s*pf: platform \)\"[^\"]*\"|\1\"$pf_url\"|" \
		-e "s|^\(\s*core: \)\"[^\"]*\"|\1\"$core_url\"|" \
		-e "s|^\(\s*html: \)\"[^\"]*\"|\1\"$html_url\"|" "$1"
	grep -q "platform \"$pf_url\"" "$1" || bad "the header of $1 names no platform URL"
	! grep -qE '"(\.\./)+(packages|platforms)/' "$1" || bad "the header of $1 still names a path"
}
mkdir -p "$work/apps/counter" "$work/apps/todomvc_tpl"
cp examples/blitz/counter.roc "$work/apps/counter/"
cp examples/blitz/todomvc_tpl/app.roc examples/blitz/todomvc_tpl/*.boink "$work/apps/todomvc_tpl/"
swap_headers "$work/apps/counter/counter.roc"
swap_headers "$work/apps/todomvc_tpl/app.roc"

counter=$work/bin/counter$exe_ext
todomvc=$work/bin/todomvc_tpl$exe_ext
# A build passes when it exits 0 and writes the executable (roc exits 2 on a warning alone,
# and a warning in a package that is not ours is no failure: release-lib.sh clean decides).
built() { # LOG EXE CODE
	local log
	log=$(cat "$1")
	if [ -f "$2" ] && { [ "$3" -eq 0 ] || clean "$log"; }; then
		say "built $(basename "$2"): $(wc -c < "$2") bytes"
	else
		bad "build of $(basename "$2") (exit $3)"
		tail -25 "$1"
		# roc prints nothing when lld fails (its error is not shown): say so, not an empty tail.
		[ -s "$1" ] || say "build of $(basename "$2"): no output from the build; an empty log with exit 1 is a link error roc does not print (link the target's inputs with lld-link to see it)"
	fi
}
code=0
(cd "$work/apps/counter" && in_home "$ROC" build $ROC_LOWER --opt=speed --output="$counter" counter.roc) > "$work/log/counter.build" 2>&1 || code=$?
built "$work/log/counter.build" "$counter" "$code"
code=0
(cd "$work/apps/todomvc_tpl" && in_home "$BOINK" build --roc="$ROC" --opt=speed --output="$todomvc" "$work/apps/todomvc_tpl/app.roc") > "$work/log/todomvc_tpl.build" 2>&1 || code=$?
built "$work/log/todomvc_tpl.build" "$todomvc" "$code"

# Headless runs, from the repository root (the scripts' paths).
# ALLOC_RECORD=1: the `allocs` lines print their counts and check nothing (uiscript.rs); the
# limits are x64 measurements, checked on x64 by blitz-release-smoke.
run() { # NAME EXE SCRIPT
	local out=$work/log/$1.out code=0
	[ -f "$2" ] || return 0
	in_home env ALLOC_RECORD=1 timeout 120 "$2" --boink-check --boink-ui "$3" > "$out" 2> "$out.err" || code=$?
	if [ "$code" -eq 0 ] && ! grep -q FAIL "$out" "$out.err"; then
		say "$1: $3 passes headless (--boink-check --boink-ui, exit 0)"
	else
		bad "$1: $3 (exit $code)"
		grep -h -A3 FAIL "$out" "$out.err" | head -12
		tail -10 "$out.err"
	fi
}
run counter "$counter" tests/blitz/sets/counter_smoke.txt
run todomvc_tpl "$todomvc" tests/blitz/sets/todomvc.txt

# The dev-free test (package-blitz.sh dev_free, without its x64glibc size limits).
for exe in "$counter" "$todomvc"; do
	[ -f "$exe" ] || continue
	nsyms=$("$NM" "$exe" 2> /dev/null | wc -l)
	syms=$("$NM" "$exe" 2> /dev/null | grep -E 'devimpl|dev_swap|devSwap|devDeinit|roc_dev' | head -5 || true)
	[ -z "$syms" ] || bad "dev-free: $exe has dev-mode symbols: $(echo $syms)"
	n=$(grep -acE '(^|[^_a-zA-Z])dev: ' "$exe" || true)
	[ "$n" = 0 ] || bad "dev-free: $exe has the text \"dev: \" ($n lines)"
	if [ "$nsyms" -gt 0 ]; then test="symbols+text"; else test="text only (no symbols)"; fi
	[ -n "$syms" ] || [ "$n" != 0 ] || say "dev-free: $(basename "$exe"): $test: no dev-mode symbol among $nsyms ($NM), no \"dev: \" text"
done

if [ "$fails" -ne 0 ]; then
	say "$fails failure(s)"
	exit 1
fi
say "all passed: roc-boink-blitz ($pf_url) on $(uname -sm)"
