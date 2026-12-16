#!/usr/bin/env bash
# Dev mode level 3 on the web platform (docs/DEV-MODEL-KEEP.md, step D4a): the TodoMVC
# model through roc_keep_save and roc_keep_load of the check host.
# Usage: tests/keep/run.sh <roc> <opt> [out dir]. Run from the repo root after
# `zig build host boink` (zig build keep-test does both).
#
# | Build                                   | Platform          | Checked by keep_test.mjs        |
# |-----------------------------------------|-------------------|---------------------------------|
# | a copy of examples/todomvc with `keep`  | check             | save, load, a refused load      |
# | a copy of examples/todomvc_tpl, `keep`  | check             | the same, from the template     |
# | examples/todomvc                        | check             | "no keep" both ways             |
# | both copies                             | release           | no keep exports; it starts      |
# | both copies without `keep`              | release           | (the same wasm as above)        |
#
# Both platforms take `main : App(Model)` (FL1): the check platform reads `main.?keep`, and
# the release platform never reads it (zig/boink/src/flavor.zig cuts the keep functions). So
# each copy's release wasm must be the same size and the same program (the same file, or the
# same up to the order of functions: tests/keep/wasm_same.py) as the release wasm of the same
# copy without `keep` (`NAME-plain/`, at the same depth: Roc lays out the wasm by the import
# paths too, so the example itself is not compared). The check build with `keep` must differ from
# the release one (tests/keep/wasm_same.py: not the same program).
set -u
roc=$1 opt=$2 out=${3:-build/keep}
export BOINK=${BOINK:-zig-out/bin/boink}
mkdir -p "$out/todomvc" "$out/todomvc_tpl" "$out/todomvc-plain" "$out/todomvc_tpl-plain"
keep_lines='
keep : Ctx.Keep(Model)
keep = { save: |m| Json.to_str_try(m).map_err(Str.inspect), load: |text, _fresh| Json.parse(text).map_err(Str.inspect) }'
# A copy of examples/<name>/app.roc one directory deeper (out is two levels below the
# root), with `keep` in its `App.{ ... }` and defined; and the same copy without it in
# <name>-plain/.
copy() { # name fields
	local name=$1 fields=$2
	sed -e 's#"\.\./\.\./#"../../../#g' "examples/$name/app.roc" > "$out/$name-plain/app.roc"
	sed -e "s/^main = App\.{ $fields }\$/main = App.{ $fields, keep }/" "$out/$name-plain/app.roc" > "$out/$name/app.roc"
	printf '%s\n' "$keep_lines" >> "$out/$name/app.roc"
	grep -qx "main = App.{ $fields, keep }" "$out/$name/app.roc" || { echo "keep: FAIL the $name copy has no keep (examples/$name/app.roc changed)"; exit 1; }
}
[ "$(dirname "$(dirname "$out")")" = . ] || { echo "keep: the out dir must be two levels below the repo root"; exit 1; }
copy todomvc 'init!, view'
copy todomvc_tpl 'init!, view, ops'
cp examples/todomvc_tpl/*.boink "$out/todomvc_tpl/"
cp examples/todomvc_tpl/*.boink "$out/todomvc_tpl-plain/"
fails=0
build() { # src out flavor
	scripts/roc-build-app.sh "$roc" "$opt" "$1" "$2" "${3:-}" || { echo "keep: FAIL build $1 ${3:-check}"; fails=$((fails + 1)); }
}
build "$out/todomvc/app.roc" "$out/todomvc-keep.wasm"
build "$out/todomvc_tpl/app.roc" "$out/todomvc_tpl-keep.wasm"
build examples/todomvc/app.roc "$out/todomvc.wasm"
build "$out/todomvc/app.roc" "$out/todomvc-keep-release.wasm" release
build "$out/todomvc_tpl/app.roc" "$out/todomvc_tpl-keep-release.wasm" release
build "$out/todomvc-plain/app.roc" "$out/todomvc-release.wasm" release
build "$out/todomvc_tpl-plain/app.roc" "$out/todomvc_tpl-release.wasm" release
[ $fails -eq 0 ] || exit 1
for n in todomvc todomvc_tpl; do
	# The rule is that `keep` adds 0 B to a release build, not that the compiler orders its
	# generated helpers the same way (it does not: with `keep` in an app, a few helpers
	# come in another order, nightly-2026-12-16-0107675). So: the same size, and the same
	# program up to the order of functions (wasm_same.py: the same types, imports, exports,
	# tables, data and the same multiset of function bodies, calls compared by callee).
	kw="$out/$n-keep-release.wasm" pw="$out/$n-release.wasm"
	ks=$(wc -c < "$kw") ps=$(wc -c < "$pw")
	if [ "$ks" != "$ps" ]; then
		echo "keep: FAIL the keep build of $n adds $((ks - ps)) bytes to the release wasm ($ps B without, $ks B with)"; fails=$((fails + 1))
	elif cmp -s "$kw" "$pw"; then
		echo "keep: the release wasm of $n is the same with and without keep ($ps B)"
	elif why=$(timeout 60 python3 -I tests/keep/wasm_same.py "$kw" "$pw"); then
		echo "keep: the release wasm of $n is the same size and program with and without keep ($ps B; the order of some functions differs)"
	else
		echo "keep: FAIL the keep build of $n changes the release wasm: $why"; fails=$((fails + 1))
	fi
	# The check's mutant: the check wasm with keep in it must differ from the release.
	timeout 60 python3 -I tests/keep/wasm_same.py "$out/$n-keep.wasm" "$out/$n-keep-release.wasm" > /dev/null && { echo "keep: FAIL wasm_same.py takes the check build of $n with keep for its release wasm"; fails=$((fails + 1)); }
done
timeout 120 node tests/keep/keep_test.mjs "$out" || fails=$((fails + 1))
[ $fails -eq 0 ] && echo "keep: ok"
[ $fails -eq 0 ]
