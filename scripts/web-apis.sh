#!/usr/bin/env bash
# The browser and device APIs of the web platform in headless Chromium: builds examples/web_apis
# with boink and runs tests/e2e/web_apis.mjs on it.
# Usage: scripts/web-apis.sh [CASE]  (default: all cases; BOINK=<boink>, ROC=<roc>)
# The cases `ports-check` and `js-check` are in this script: they run boink only. The case `warn`
# also needs a release build.
# It needs the web host and boink (zig build host boink plugin-host).
set -u
root=$(cd "$(dirname "$0")/.." && pwd)
cd "$root" || exit 1
boink=${BOINK:-$root/zig-out/bin/boink}
roc=${ROC:-$root/tools/roc/roc}
[ -x "$boink" ] || { echo "web-apis: no $boink: run zig build host boink plugin-host first" >&2; exit 1; }
export TMPDIR="$root/.tmp/tmp" PLAYWRIGHT_BROWSERS_PATH="$root/tools/ms-playwright" PW="$root/tools/playwright/node_modules/playwright/index.mjs"
mkdir -p "$TMPDIR"
[ -f "$PW" ] || { echo "web-apis: Playwright not found in tools/ (scripts/fetch-tools.sh)" >&2; exit 1; }
case=${1:-all}
build() { # the app.roc to build, and the options
	timeout 600 "$boink" build --roc="$roc" "${@:2}" "$1" > .tmp/web-apis-build.log 2>&1
}
must_build() {
	build "$@" || {
		echo "web-apis: $1 did not build" >&2
		cat .tmp/web-apis-build.log >&2
		exit 1
	}
}
# A copy of the app, at the depth of examples/web_apis, so the paths of its header hold.
copy_app() { # the directory
	rm -rf "$1" && mkdir -p "$1" && cp examples/web_apis/{app.roc,Page.boink,ports.js,Fx.roc,Fx.js,Holder.js} "$1/"
}

# A port that the app sends and ports.js does not export stops the build.
ports_check() {
	copy_app .tmp/web-apis-ports
	sed -i 's/^export function ready/export function renamed/' .tmp/web-apis-ports/ports.js
	if ! build .tmp/web-apis-ports/app.roc && grep -q 'PORT HANDLER' .tmp/web-apis-build.log; then
		echo "PASS ports-check: a missing export is PORT HANDLER"
		return 0
	fi
	echo "FAIL ports-check: the build did not stop with PORT HANDLER" >&2
	cat .tmp/web-apis-build.log >&2
	return 1
}

# An effect that Fx.js does not export stops the build.
js_check() {
	copy_app .tmp/web-apis-js
	sed -i 's/^export const bump/export const renamed/' .tmp/web-apis-js/Fx.js
	if ! build .tmp/web-apis-js/app.roc && grep -q 'JS EFFECT EXPORT' .tmp/web-apis-build.log; then
		echo "PASS js-check: a missing export is JS EFFECT EXPORT"
		return 0
	fi
	echo "FAIL js-check: the build did not stop with JS EFFECT EXPORT" >&2
	cat .tmp/web-apis-build.log >&2
	return 1
}

failed=0
if [ "$case" = ports-check ] || [ "$case" = all ]; then
	ports_check || failed=1
	[ "$case" = ports-check ] && exit "$failed"
fi
if [ "$case" = js-check ] || [ "$case" = all ]; then
	js_check || failed=1
	[ "$case" = js-check ] && exit "$failed"
fi
release=
if [ "$case" = warn ] || [ "$case" = all ]; then
	copy_app .tmp/web-apis-release
	must_build .tmp/web-apis-release/app.roc
	release=.tmp/web-apis-release/dist
fi
if [ "$case" = not-here ] || [ "$case" = all ]; then
	rm -rf .tmp/web-apis-not-here && mkdir -p .tmp/web-apis-not-here
	cp tests/spec/not_here.roc .tmp/web-apis-not-here/app.roc
	must_build .tmp/web-apis-not-here/app.roc
	export NOT_HERE="$root/.tmp/web-apis-not-here/dist"
fi
if [ "$case" = kinds ] || [ "$case" = all ]; then
	rm -rf .tmp/web-apis-kinds && mkdir -p .tmp/web-apis-kinds
	cp tests/spec/tape_media.roc .tmp/web-apis-kinds/app.roc
	must_build .tmp/web-apis-kinds/app.roc
	export KINDS="$root/.tmp/web-apis-kinds/dist"
fi
# The check host has the render law.
must_build examples/web_apis/app.roc --check
port=$(scripts/free-port.sh 4 8900) || exit 1
timeout 300 node tests/e2e/web_apis.mjs "$case" examples/web_apis/dist "$port" ${release:+"$release"} || failed=1
exit "$failed"
