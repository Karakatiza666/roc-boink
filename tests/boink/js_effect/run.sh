#!/usr/bin/env bash
# The messages of JS effects (zig/boink/src/jsfx.zig) and the `fx` table of a site. roc is a
# stand-in that says yes, and the platform a stand-in directory, so nothing is built. Cases: a
# `boink check` of a web app with each mistake; a `boink check` of a DVUI app that imports an effect
# module, and without that import; `boink site` of a wasm that holds the mark of core Js.
# messages.txt has what boink says. Usage: run.sh <boink> <roc> <work dir>. BLESS=1 writes messages.txt.
set -u
boink=$1 work=$3
here=$(cd "$(dirname "$0")" && pwd)
rm -rf "$work"; mkdir -p "$work/bin" "$work/platforms/web/www" "$work/app"
printf '#!/bin/sh\necho "0 errors and 0 warnings found in 1 ms"\n' > "$work/bin/roc"
chmod +x "$work/bin/roc"
: > "$work/platforms/web/main.roc"
printf 'export async function mount(o) {}\n' > "$work/platforms/web/www/runtime.js"
printf 'export function effects() {}\n' > "$work/platforms/web/www/effects.js"
cd "$work/app" || exit 1
# say NAME COMMAND...: boink's words and its exit code.
say() {
	local name=$1; shift
	{ echo "== $name"; timeout 60 "$@" 2>&1; echo "exit $?"; } >> ../messages.got
}
printf 'app [main] {\n\tpf: platform "../platforms/web/main.roc",\n}\nimport Pdf\n' > app.roc
printf 'import core.Js\n\nPdf :: [].{\n\ttext = Js.call("Pdf.text")\n\tpages = Js.call("Pdf.pages")\n\tbad = Js.call(name)\n\tlost = Js.events("Maps.moves")\n}\n' > Pdf.roc
printf 'export default 1;\nexport async function text() {\n\tawait fetch("/a");\n\tlocalStorage.x = 1; // boink-allow: localStorage\n}\n' > Pdf.js
say 'check: each mistake' env ROC="$work/bin/roc" "$boink" check --roc="$work/bin/roc" app.roc

printf 'app [main] {\n\tpf: platform "../../platforms/dvui/main.roc",\n}\nimport Util\n' > app.roc
printf 'import Pdf\n\nUtil :: [].{}\n' > Util.roc
say 'check: DVUI imports an effect module' env ROC="$work/bin/roc" "$boink" check --roc="$work/bin/roc" app.roc
printf 'Util :: [].{}\n' > Util.roc
say 'check: DVUI with no import of it' env ROC="$work/bin/roc" "$boink" check --roc="$work/bin/roc" app.roc

printf 'app [main] {\n\tpf: platform "../platforms/web/main.roc",\n}\nimport Pdf\n' > app.roc
printf 'import core.Js\n\nPdf :: [].{\n\ttext = Js.call("Pdf.text")\n}\n' > Pdf.roc
printf 'export async function text() {}\n' > Pdf.js
printf 'wasm boink:core.Js\tPdf.text' > app.wasm
say 'site: the fx table' env ROC="$work/bin/roc" "$boink" site --roc="$work/bin/roc" --wasm=app.wasm app.roc
grep -q "'Pdf': new URL('./fx/Pdf\.[0-9a-f]*\.js'" dist/_boink/boot.js && ls dist/_boink/fx/Pdf.*.js > /dev/null && ls dist/_boink/effects.*.js > /dev/null ||
	{ echo 'js_effect: no fx table, module or effects.js in the site'; cat dist/_boink/boot.js; exit 1; }

cd "$here" || exit 1
[ -z "${BLESS:-}" ] || cp "$work/messages.got" messages.txt
diff -u messages.txt "$work/messages.got" || { echo "js_effect: messages.txt differs"; exit 1; }
