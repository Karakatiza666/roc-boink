#!/usr/bin/env bash
# The browser tests of the web add-ons devices.js, assets.js, audio.js, text.js and saves.js
# (zig build web-addons, and web-addons-NAME for one of them). The script finds the tests by their
# file names, so a new test needs no change here. NAME is device, asset, audio, text or saves:
#   tests/spec/specs/NAME_*.scm   a spec with web in its `(hosts ...)`, against its golden on the web
#                                 runner. The browser has WebGPU only for a spec with the comment line
#                                 `; web-addons: webgpu`. Its app is that of its `(app "...")`:
#                                 tests/spec/APP.roc or tests/spec/APP/app.roc. A page and files of
#                                 the app are in tests/spec/APP/www/test-page.html and
#                                 tests/spec/APP/assets/ (platforms/web/www/serve.mjs).
#   NAME*_web.mjs                 in tests/spec/specs/ or tests/e2e/: a Node program with Playwright
#                                 (its path is in PW). It gets the www directory, the app.wasm and an
#                                 empty work directory, and exits 1 on a failed check. The app of
#                                 X_web.mjs is X_app.roc beside it, else tests/spec/X.roc, else
#                                 tests/spec/NAME.roc.
# Usage: scripts/web-addons.sh <roc> <opt> <port> [NAME...], from the repo root after
# `zig build host boink`. Work files: .tmp/web-addons/. Apps: build/web-addons/.
. "$(dirname "$0")/roc-env.sh"
set -u
root=$(cd "$(dirname "$0")/.." && pwd)
cd "$root" || exit 2
[ $# -ge 3 ] || { echo "usage: scripts/web-addons.sh <roc> <opt> <port> [NAME...]" >&2; exit 2; }
roc=$1 opt=$2 port=$3
shift 3
names=("$@")
[ $# -gt 0 ] || names=(device asset audio text saves)
work=$root/.tmp/web-addons
apps=build/web-addons
export TMPDIR=$root/.tmp/tmp
mkdir -p "$TMPDIR" "$work" "$apps"
exec 9> "$work/lock"
flock 9
pw=$root/tools/playwright/node_modules
[ -x "$pw/.bin/playwright" ] || { echo "web-addons: Playwright not found in tools/ (scripts/fetch-tools.sh)" >&2; exit 1; }
export PATH="$pw/.bin:$PATH" PLAYWRIGHT_BROWSERS_PATH="$root/tools/ms-playwright" PW="$pw/playwright/index.mjs"
bad=0
fail() { echo "web-addons: $*" >&2; bad=1; }

declare -A built=()
# build SOURCE NAME: build/web-addons/NAME.wasm, once in a run.
build() {
	[ -z "${built[$2]:-}" ] || { [ "${built[$2]}" = ok ]; return; }
	built[$2]=failed
	rm -f "$apps/$2.wasm"
	if ! scripts/roc-build-app.sh "$roc" "$opt" "$1" "$apps/$2.wasm" > "$work/$2.build" 2>&1 || [ ! -s "$apps/$2.wasm" ]; then
		cat "$work/$2.build" >&2
		fail "$1 did not build"
		return 1
	fi
	built[$2]=ok
}

shopt -s nullglob
specs=()
gpu_specs=()
for name in "${names[@]}"; do
	found=0
	for s in tests/spec/specs/"$name"_*.scm; do
		grep -qE '\(hosts [^)]*\bweb\b' "$s" || continue
		found=1
		src=$(grep -oE '\(app "[^"]*"( web)?\)' "$s" | head -1 | cut -d'"' -f2)
		[ -n "$src" ] || { fail "$s names no app"; continue; }
		app=$(basename "$src" .roc)
		[ "$app" != app ] || app=$(basename "$(dirname "$src")")
		build "$src" "$app" || continue
		if grep -qx '; web-addons: webgpu' "$s"; then gpu_specs+=("$s"); else specs+=("$s"); fi
	done
	for t in tests/spec/specs/"$name"*_web.mjs tests/e2e/"$name"*_web.mjs; do
		found=1
		x=$(basename "$t" _web.mjs)
		src=$(dirname "$t")/${x}_app.roc
		[ -f "$src" ] || src=tests/spec/$x.roc
		[ -f "$src" ] || src=tests/spec/$name.roc
		[ -f "$src" ] || { fail "$t has no app (${x}_app.roc beside it, tests/spec/$x.roc or tests/spec/$name.roc)"; continue; }
		build "$src" "$(basename "$src" .roc)" || continue
		rm -rf "$work/$x"
		mkdir -p "$work/$x"
		if timeout 300 node "$t" platforms/web/www "$apps/$(basename "$src" .roc).wasm" "$work/$x" > "$work/$x.log" 2>&1; then
			echo "web-addons: $t ok ($(grep -c '^PASS' "$work/$x.log") checks)"
		else
			grep -v '^PASS' "$work/$x.log" >&2
			fail "$t failed (log $work/$x.log)"
		fi
	done
	[ $found = 1 ] || echo "web-addons: $name has no test yet"
done
if [ ${#gpu_specs[@]} -gt 0 ]; then
	SPEC_WEBGPU=1 scripts/spec-web.sh "$roc" "$opt" "$port" --serve-dir "$apps" "${gpu_specs[@]}" || bad=1
fi
if [ ${#specs[@]} -gt 0 ]; then
	scripts/spec-web.sh "$roc" "$opt" "$port" --serve-dir "$apps" "${specs[@]}" || bad=1
fi
[ $bad = 0 ] && echo "web-addons: ok ($SECONDS s)" || echo "web-addons: FAIL ($SECONDS s)" >&2
exit $bad
