#!/usr/bin/env bash
# The boot hold of the web spec runner is test-only (docs/BOINK_SPECS.md 6.18, row JF3): the
# release flavor pays 0 B for it. So does the hook that hides JSPI (platforms/web/www/test-nojspi.js,
# `window.testNoJspi`, RD1a), and the one that blocks storage
# (test-blocked-storage.js, `window.testBlockedStorage`): their names are checked as the hold's are.
# The hold is platforms/web/www/test-hold.js, which serve.mjs puts
# in a page whose URL has `hold`; it sets `window.boinkHold` and `window.testHold`. This check
# takes the files the release flavor is made of (runtime.js, and every source of the release
# wasm: platforms/web, hostlib, packages/core, packages/html; not the test pages, serve.mjs or
# the dev server) and makes each without the hook (its lines that name `boinkHold` or `testHold`
# left out): each must be byte-identical with it, so runtime.js and the release wasm, made from
# the same bytes, are byte-identical with and without the hook. A WASM given with --wasm must not
# hold either name.
#
#   scripts/hold-check.sh [--wasm FILE]... [FILE...]
#
# FILE... (default: the release flavor's files of the tree) are checked in place of the default
# set; scripts/spec-web.sh runs it on the tree, and on a runtime.js with the hold put in it (the
# mutant that must fail here). Exit 1 when a file differs, with its name.
set -u
root=$(cd "$(dirname "$0")/.." && pwd)
cd "$root" || exit 2
wasm=()
while [ "${1:-}" = --wasm ]; do
	wasm+=("$2")
	shift 2
done
if [ $# -gt 0 ]; then
	files=("$@")
else
	mapfile -t files < <(git ls-files -co --exclude-standard platforms/web hostlib packages/core packages/html |
		grep -Ev '^platforms/web/www/(test-[^/]*\.js|serve\.mjs|dev\.mjs|dev-client\.js|index\.html)$' |
		grep -Ev '^hostlib/[^ ]*/licenses/')  # upstream license texts, kept byte for byte
fi
bad=0
for f in "${files[@]}"; do
	[ -f "$f" ] || continue
	if ! grep -av -e boinkHold -e testHold -e testNoJspi -e testBlockedStorage "$f" | cmp -s - "$f"; then
		echo "hold-check: $f is not the same without the boot hold (it names boinkHold, testHold, testNoJspi or testBlockedStorage)" >&2
		bad=1
	fi
done
for w in "${wasm[@]}"; do
	if grep -aq -e boinkHold -e testHold -e testNoJspi -e testBlockedStorage "$w"; then
		echo "hold-check: $w names the boot hold" >&2
		bad=1
	fi
done
[ $bad = 0 ] && echo "hold-check: the release flavor's ${#files[@]} files${wasm:+ and ${#wasm[@]} wasm} are the same without the boot hold"
exit $bad
