#!/usr/bin/env bash
# Check and build every lesson app of the tutorial (tutorial/README.md).
#
#   scripts/tutorial-check.sh [web|desktop|DIR...]
#
# No argument or `web`: each tutorial/basics/NN-*/ and tutorial/web/NN-*/ with an app.roc gets
# `boink check`, `boink test` when its .boink files have an `expect`, then `boink build` into .tmp/tutorial/ (a web lesson ends as a wasm file).
# `desktop`: each tutorial/desktop/NN-*/ the same, on the Blitz platform (see desktop_build).
# DIR...: just those lesson directories. A lesson fails when its check or build fails; the
# script runs all of them, lists the failures and exits 1. It needs `zig build boink` and the
# web hosts (`zig build`), which it makes when they are not there (`desktop`: the Blitz host). Run it capped: the ci
# steps `tutorial` and `tutorial-desktop` do (scripts/ci.sh), or
#   scripts/job.sh medium --timeout 600 -- scripts/tutorial-check.sh
set -u
root=$(cd "$(dirname "$0")/.." && pwd)
cd "$root"
ROC=${ROC:-tools/roc/roc}
ZIG=${ZIG:-tools/zig/zig}
export TMPDIR=${TMPDIR:-$root/.tmp/tmp}
out=$root/.tmp/tutorial
mkdir -p "$TMPDIR" "$out"

arg=${1:-web}
case $arg in
	web) mapfile -t dirs < <(ls -d tutorial/basics/*/ tutorial/web/*/ 2>/dev/null | sort) ;;
	desktop) mapfile -t dirs < <(ls -d tutorial/desktop/*/ 2>/dev/null | sort) ;;
	*) dirs=("$@") ;;
esac
[ ${#dirs[@]} -gt 0 ] || { echo "tutorial-check: no lesson directories" >&2; exit 1; }

[ -x zig-out/bin/boink ] || "$ZIG" build -Droc="$ROC" boink || exit 1
case $arg in
	desktop) ls platforms/blitz/targets/*/libhost.a > /dev/null 2>&1 || scripts/blitz.sh host || exit 1 ;;
	*) [ -f platforms/web/targets/wasm32/host.wasm ] || "$ZIG" build -Droc="$ROC" || exit 1 ;;
esac
boink=zig-out/bin/boink

# desktop_build DIR OUT: the Blitz build of a desktop lesson: the app as a native executable
# (never run here: it would open a window). Needs the Blitz host (scripts/blitz.sh host, heavy:
# a cargo build, about 5.5 GiB and 160 s cold; the ci step tutorial-desktop is in HEAVY_STEPS).
desktop_build() {
	"$boink" build --roc="$ROC" --opt=size --output="$2" "$1/app.roc"
}

fails=()
for d in "${dirs[@]}"; do
	d=${d%/}
	[ -f "$d/app.roc" ] || continue
	name=$(echo "${d#tutorial/}" | tr / -)
	echo "[tutorial] $d: boink check"
	if ! "$boink" check --roc="$ROC" "$d/app.roc"; then fails+=("$d (check)"); continue; fi
	if grep -lq '^expect' "$d"/*.boink 2>/dev/null; then
		echo "[tutorial] $d: boink test"
		"$boink" test --roc="$ROC" "$d/app.roc" || { fails+=("$d (test)"); continue; }
	fi
	echo "[tutorial] $d: build"
	if [ "$arg" = desktop ]; then
		desktop_build "$d" "$out/$name" || fails+=("$d (build)")
	else
		"$boink" build --roc="$ROC" --output="$out/$name.wasm" "$d/app.roc" || fails+=("$d (build)")
	fi
done
if [ ${#fails[@]} -gt 0 ]; then
	echo "[tutorial] FAILED: ${fails[*]}" >&2
	exit 1
fi
echo "[tutorial] ${#dirs[@]} lessons ok"
