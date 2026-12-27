#!/usr/bin/env bash
# The static parts of an exported site are right (docs/design/static-export-design.md 4.3, 11): the app
# tests/static_dom, with a case of each rule, is built by `boink build` and by `boink build --live`,
# whose wasm has all of the content, and tests/e2e/static_dom.mjs compares the two sites and the
# exported files in headless Chromium. Then the wasm is searched: no text of a static part is in it.
#
#   all    each page has a file: the layout and `404.html` are static too
#   more   with more/: a page behind a guard, one with no `pages`, and a live title. The layout and the
#          titles are live
#   one    tests/static_dom/one: an app with no routes, whose static parts are filled after a repair
#   example  examples/export, the app that a reader copies
#
# Usage: static-dom.sh <roc> [case ...]. Linux on x86_64 only, as the export. Work files:
# .tmp/static-dom-* (two levels below the repo root, as the app, so its platform paths hold).
. "$(dirname "$0")/roc-env.sh"
set -u
root=$(cd "$(dirname "$0")/.." && pwd)
roc=$(cd "$(dirname "$1")" && pwd)/$(basename "$1")
shift
cd "$root" || exit 2
[ "$(uname -sm)" = "Linux x86_64" ] || { echo "static-dom: no export on this system"; exit 0; }
export TMPDIR=$root/.tmp/tmp
mkdir -p "$TMPDIR"
boink=${BOINK:-$root/zig-out/bin/boink}
[ -x "$boink" ] || { echo "static-dom: no $boink: run zig build boink first" >&2; exit 1; }
export PW=$root/tools/playwright/node_modules/playwright/index.mjs PLAYWRIGHT_BROWSERS_PATH=$root/tools/ms-playwright
[ -f "$PW" ] || { echo "static-dom: Playwright not found in tools/ (scripts/fetch-tools.sh)" >&2; exit 1; }
fail=0
bad() { echo "FAIL static-dom: $*"; fail=1; }

# build DIR [option]: the site DIR/dist.
build() {
	local rc
	timeout 600 "$boink" build --check --roc="$roc" "${@:2}" "$1/app.roc" >"$1.log" 2>&1
	rc=$?
	if { [ $rc -ne 0 ] && [ $rc -ne 2 ]; } || [ ! -f "$1/dist/index.html" ]; then
		tail -40 "$1.log" >&2
		echo "static-dom: $1 did not build" >&2
		exit 1
	fi
}
# words FILE WORD: how often WORD is in the file.
words() { grep -ao "$2" "$1" | wc -l; }

for case in "${@:-all more one example}"; do for case in $case; do
	app=.tmp/static-dom-$case
	rm -rf "$app" "$app-live"
	if [ "$case" = one ]; then cp -r tests/static_dom/one "$app"
	elif [ "$case" = example ]; then
		cp -r examples/export "$app"
		rm -rf "$app/dist" "$app/.boink"
	else
		cp -r tests/static_dom "$app"
		[ "$case" != more ] || cp -r tests/static_dom/more/. "$app/routes/"
		rm -r "$app/more" "$app/one"
	fi
	cp -r "$app" "$app-live"
	build "$app"
	# With the static text in the export program too, the files are the same (statichtml.zig).
	rm -rf "$app-whole"
	mv "$app/dist" "$app-whole"
	build "$app" --whole
	diff -r "$app-whole" "$app/dist" >/dev/null || bad "$case: not the files of --whole"
	build "$app-live" --live
	base=/site
	[ "$case" != one ] || base=
	[ "$case" != example ] || base=/export
	timeout 300 node tests/e2e/static_dom.mjs "$app/dist" "$app-live/dist" $base || fail=1
	wasm=$(ls "$app"/dist/_boink/app.*.wasm)
	full=$(ls "$app-live"/dist/_boink/app.*.wasm)
	grep '^wasm:' "$app.log" || bad "$case: no line of the wasm in the summary"
	# A text of a static part, and one of a live part.
	only=ONLYHTML in=INWASM
	if [ "$case" = example ]; then only='does not change' in='and read on'; fi
	[ "$(words "$full" "$only")" -gt 0 ] || bad "$case: the live wasm has no text"
	[ "$(words "$wasm" "$in")" -gt 0 ] || bad "$case: a live text is not in the wasm"
	if [ "$case" != more ]; then
		[ "$(words "$wasm" "$only")" = 0 ] || { bad "$case: static text is in the wasm"; grep -ao "[ -~]\{0,60\}$only" "$wasm" | head; }
	fi
	! grep -q 'STATIC SCRIPT' "$app.log" || bad "$case: a warning of a script"
done; done
[ $fail = 0 ] && echo "static-dom ok"
exit $fail
