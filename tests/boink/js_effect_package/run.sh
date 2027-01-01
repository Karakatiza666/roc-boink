#!/usr/bin/env bash
# The JS effects of Boink packages (zig/boink/src/jsfx.zig): two local packages `maps` and `geo`,
# each with a `Maps` effect module, and the app's own `Maps`. `boink check` copies the packages and
# puts their keys before the names in the copies; `boink site` of a wasm that holds the mark of core
# Js has three entries in the table `fx`. Then a missing export in a package: JS EFFECT EXPORT with
# the path of the package. roc is a stand-in that says yes, and the platform a stand-in directory.
# With esbuild (ESBUILD_DIR, else site/node_modules), also the bundled site.
# Usage: run.sh <boink> <roc> <work dir>
set -u
boink=$(cd "$(dirname "$1")" && pwd)/$(basename "$1") work=$3
repo=$(cd "$(dirname "$0")/../../.." && pwd)
fail=0
rm -rf "$work"; mkdir -p "$work/bin" "$work/platforms/web/www" "$work/app"
work=$(cd "$work" && pwd)
printf '#!/bin/sh\necho "0 errors and 0 warnings found in 1 ms"\n' > "$work/bin/roc"
chmod +x "$work/bin/roc"
: > "$work/platforms/web/main.roc"
printf 'export async function mount(o) {}\n' > "$work/platforms/web/www/runtime.js"
printf 'export function effects() {}\n' > "$work/platforms/web/www/effects.js"

# module DIR FUNCTION: `Maps.roc` with the effect `Maps.FUNCTION` and its `Maps.js`.
module() {
	printf 'import core.Js\n\nMaps :: [].{\n\tfind = Js.call("Maps.%s")\n}\n' "$2" > "$1/Maps.roc"
	printf 'export function %s() { return "%s"; }\n' "$2" "$2" > "$1/Maps.js"
}
for p in maps geo; do
	mkdir -p "$work/$p"
	printf 'package [Maps] {}\n' > "$work/$p/main.roc"
	module "$work/$p" "${p}_find"
done
module "$work/app" find
cd "$work/app" || exit 1
printf 'app [main] {\n\tpf: platform "../platforms/web/main.roc",\n\tmaps: "../maps/main.roc",\n\tgeo: "../geo/main.roc",\n}\nimport Maps\nimport maps.Maps as A\nimport geo.Maps as B\n' > app.roc
printf 'wasm boink:core.Js\tMaps.find' > app.wasm

ok() { echo "ok   $1"; }
bad() { echo "FAIL $1"; fail=1; }
check() {
	got=$(timeout 60 "$boink" check --roc="$work/bin/roc" app.roc 2>&1)
	status=$?
}
site() {
	rm -rf dist
	got=$(timeout 120 "$boink" site --roc="$work/bin/roc" --wasm=app.wasm app.roc 2>&1)
	status=$?
}
# entry ID STEM: the boot has the table entry ID with the file fx/STEM.<hash>.js, which is there.
entry() {
	if grep -q "'$1': new URL('./fx/$2\.[0-9a-zA-Z]*\.js'" dist/_boink/boot.js && ls dist/_boink/fx/"$2".*.js > /dev/null 2>&1; then
		ok "the table has $1"
	else
		bad "no entry $1 for fx/$2.<hash>.js"; grep -A8 'fx:' dist/_boink/boot.js; ls dist/_boink/fx
	fi
}

check
[ "$status" -eq 0 ] && ok "check" || { bad "check: exit $status"; echo "$got"; }
for p in maps geo; do
	grep -qF "Js.call(\"$p/Maps.${p}_find\")" ".boink/app/_pkg/$p/Maps.roc" && ok "the copy of $p has its key" || bad "the copy of $p has no key"
	grep -qF "Js.call(\"Maps.${p}_find\")" "../$p/Maps.roc" && ok "the source of $p stays" || bad "the source of $p changed"
done
site
[ "$status" -eq 0 ] || { bad "site: exit $status"; echo "$got"; }
entry Maps Maps
entry maps/Maps maps-Maps
entry geo/Maps geo-Maps

# A package that the header names no more has no entry.
cp app.roc "$work/app.roc.bak"
sed -i '/geo/d' app.roc
check
site
if [ "$status" -eq 0 ] && ! grep -q "'geo/Maps'" dist/_boink/boot.js; then ok "no entry for a removed package"; else bad "geo/Maps stays after its package left the header"; echo "$got"; fi
cp "$work/app.roc.bak" app.roc

es=${ESBUILD_DIR:-$repo/site/node_modules}
if [ -x "$es/@esbuild/linux-x64/bin/esbuild" ]; then
	mkdir -p node_modules/@esbuild
	cp -r "$es/esbuild" node_modules/
	cp -r "$es/@esbuild/linux-x64" node_modules/@esbuild/
	printf "import { at } from './at.js';\nexport function maps_find() { return at; }\n" > "$work/maps/Maps.js"
	printf "export const at = 'the place of maps';\n" > "$work/maps/at.js"
	check
	site
	[ "$status" -eq 0 ] || { bad "bundled site: exit $status"; echo "$got"; }
	entry maps/Maps maps-Maps
	grep -q 'the place of maps' dist/_boink/fx/maps-Maps.*.js 2>/dev/null && ok "the bundle of maps has its import" || bad "maps-Maps has no text of at.js"
	entry geo/Maps geo-Maps
else
	echo "skip the bundled site: no esbuild in $es (ESBUILD_DIR)"
fi

printf 'export function other() {}\n' > "$work/geo/Maps.js"
check
if [ "$status" -ne 0 ] && printf '%s\n' "$got" | grep -qF '../geo/Maps.js has no `export function geo_find`' && printf '%s\n' "$got" | grep -qF '../geo/Maps.roc:4:'; then
	ok "JS EFFECT EXPORT with the path of the package"
else
	bad "a missing export of geo: exit $status:"; echo "$got"
fi

exit $fail
