#!/usr/bin/env bash
# Dev mode level 3 on the web platform (docs/DEV-MODEL-KEEP.md, step D4a): the TodoMVC
# model through roc_keep_save and roc_keep_load of the check host.
# Usage: tests/keep/run.sh <roc> <opt> [out dir]. Run from the repo root after
# `zig build host boink` (zig build keep-test does both).
#
# | Build                                   | Flavor            | Checked by keep_test.mjs        |
# |-----------------------------------------|-------------------|---------------------------------|
# | a copy of examples/todomvc with `keep`  | keep (check host) | save, load, a refused load      |
# | a copy of examples/todomvc_tpl, `keep`  | ops-keep          | the same, from the template     |
# | examples/todomvc                        | check, plain      | "no keep" both ways             |
# | the todomvc copy, no flavor word        | check, plain      | "no keep" both ways             |
# | both copies                             | release           | no keep exports; it starts      |
# | both copies without `keep`              | release           | (the same program as above)     |
#
# Only the `keep` word of scripts/roc-build-app.sh chooses the keep flavors (plain builds
# do not, docs/BUILD_FLAVORS.md S7), so an app that exposes `keep` builds plain without it.
# A release build ignores `keep`: each copy's release wasm must be the same program as the
# release wasm of the same copy without `keep` (`NAME-plain/`, at the same depth: Roc lays
# out the wasm by the import paths too, so the example itself is not compared).
# tests/keep/wasm_same.py compares them: equal sections and the same functions, in any order
# (on nightly-2026-11-30-67e986d, `keep` reorders two table slots of todomvc's release wasm;
# wasm_same.py says why that is the same program). The keep flavor must differ.
set -u
roc=$1 opt=$2 out=${3:-build/keep}
export BOINK=${BOINK:-zig-out/bin/boink}
mkdir -p "$out/todomvc" "$out/todomvc_tpl" "$out/todomvc-plain" "$out/todomvc_tpl-plain"
keep_lines='
keep : Ctx.Keep(Model)
keep = { save: |m| Json.to_str_try(m).map_err(Str.inspect), load: |text, _fresh| Json.parse(text).map_err(Str.inspect) }'
# A copy of examples/<name>/app.roc one directory deeper (out is two levels below the
# root), with `keep` exposed and defined; and the same copy without it in <name>-plain/.
copy() { # name header
	local name=$1 header=$2
	sed -e 's#"\.\./\.\./#"../../../#g' "examples/$name/app.roc" > "$out/$name-plain/app.roc"
	sed -e "s/^app \[$header\]/app [$header, keep]/" "$out/$name-plain/app.roc" > "$out/$name/app.roc"
	printf '%s\n' "$keep_lines" >> "$out/$name/app.roc"
	grep -q "^app \[$header, keep\]" "$out/$name/app.roc" || { echo "keep: FAIL the $name copy has no keep (examples/$name/app.roc changed)"; exit 1; }
}
[ "$(dirname "$(dirname "$out")")" = . ] || { echo "keep: the out dir must be two levels below the repo root"; exit 1; }
copy todomvc 'Model, init!, view'
copy todomvc_tpl 'Model, init!, view, ops'
cp examples/todomvc_tpl/*.boink "$out/todomvc_tpl/"
cp examples/todomvc_tpl/*.boink "$out/todomvc_tpl-plain/"
fails=0
build() { # src out flavor
	scripts/roc-build-app.sh "$roc" "$opt" "$1" "$2" "${3:-}" || { echo "keep: FAIL build $1 ${3:-check}"; fails=$((fails + 1)); }
}
build "$out/todomvc/app.roc" "$out/todomvc-keep.wasm" keep
build "$out/todomvc_tpl/app.roc" "$out/todomvc_tpl-keep.wasm" keep
build examples/todomvc/app.roc "$out/todomvc.wasm"
build "$out/todomvc/app.roc" "$out/todomvc-keep-plain.wasm"
build "$out/todomvc/app.roc" "$out/todomvc-keep-release.wasm" release
build "$out/todomvc_tpl/app.roc" "$out/todomvc_tpl-keep-release.wasm" release
build "$out/todomvc-plain/app.roc" "$out/todomvc-release.wasm" release
build "$out/todomvc_tpl-plain/app.roc" "$out/todomvc_tpl-release.wasm" release
[ $fails -eq 0 ] || exit 1
for n in todomvc todomvc_tpl; do
	timeout 60 python3 -I tests/keep/wasm_same.py "$out/$n-keep-release.wasm" "$out/$n-release.wasm" || { echo "keep: FAIL the release wasm of $n with keep differs from the one without"; fails=$((fails + 1)); }
	# The check's mutant: the wasm with keep in it (the keep flavor) must differ from the release.
	timeout 60 python3 -I tests/keep/wasm_same.py "$out/$n-keep.wasm" "$out/$n-keep-release.wasm" > /dev/null && { echo "keep: FAIL wasm_same.py takes the keep flavor of $n for its release wasm"; fails=$((fails + 1)); }
done
timeout 120 node tests/keep/keep_test.mjs "$out" || fails=$((fails + 1))
[ $fails -eq 0 ] && echo "keep: ok"
[ $fails -eq 0 ]
