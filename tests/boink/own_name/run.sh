#!/usr/bin/env bash
# roc's warning `type shadowed` for a type with the name of its module (`Vec3.Vec3`), in an app
# with no template: boink hides it and ends with code 0. Another warning stays, with code 2.
# Usage: run.sh <boink> <roc> <work dir> (scripts/boink-test.sh runs it from the repo root).
#
# | Case   | Module of the app                    | Exit | Output         |
# |--------|--------------------------------------|------|----------------|
# | own    | `Vec3` with the type `Vec3`          | 0    | no warning     |
# | unused | the same, and an unused local        | 2    | only `unused`  |
# | fails  | `own`, with an `expect` that fails   | 1    | `test` only    |
set -u
boink=$1 roc=$2 work=$3
root=$(pwd)
rm -rf "$work"
fail=0
app() { # dir value extra
	mkdir -p "$1"
	local r
	r=$(realpath --relative-to="$1" "$root")
	printf 'Vec3 := [].{\n\n    Vec3 : { x : U64, y : U64 }\n\n    sum : Vec3.Vec3 -> U64\n    sum = |v| {\n%b        v.x + v.y\n    }\n}\n' "$3" >"$1/Vec3.roc"
	cat >"$1/app.roc" <<T
app [Model, main] {
	core: "$r/packages/core/main.roc",
	html: "$r/packages/html/main.roc",
	pf: platform "$r/platforms/web/main.roc",
}

import core.App
import core.Ctx
import core.View
import html.Html exposing [text]
import Vec3

Model : { n : U64 }

main = App.{ init!, view }

init! : Str, Ctx(Model) => Model
init! = |_, _| { n: Vec3.sum({ x: 1, y: 2 }) }

view : View(Model)
view = text("x")

expect Vec3.sum({ x: 1, y: 2 }) == $2
T
}
# run NAME DIR WANT-EXIT WANT|- COMMAND ARG...: `-` wants no warning in the output.
run() {
	local name=$1 dir=$2 want=$3 text=$4 out status ok=1
	shift 4
	out=$(cd "$work/$dir" && timeout 300 "$boink" "$@" --roc="$roc" app.roc 2>&1)
	status=$?
	[ $status -eq "$want" ] || ok=0
	if grep -q 'type shadowed' <<<"$out"; then ok=0; fi
	if [ "$text" = - ]; then
		if grep -q '●' <<<"$out"; then ok=0; fi
	else
		grep -q -- "$text" <<<"$out" || ok=0
	fi
	if [ $ok = 1 ]; then echo "PASS own_name: $name"; else
		echo "FAIL own_name: $name: exit $status, want $want"
		printf '%s\n' "$out" | head -40
		fail=1
	fi
}
app "$work/own" 3 ''
app "$work/unused" 3 '        left = v.x\n'
app "$work/fails" 4 ''
# Without the warning of roc the cases show nothing.
if (cd "$work/own" && timeout 300 "$roc" check app.roc 2>&1) | grep -q 'type shadowed'; then echo "PASS own_name: roc warns"; else echo "FAIL own_name: roc does not warn"; fail=1; fi
run check own 0 - check
run test own 0 - test -j1
run build own 0 - build --check -j1
run "check, another warning" unused 2 '● unused' check
run "test, another warning" unused 2 '● unused' test -j1
run "test, a failed expect" fails 1 'app.roc' test -j1
exit $fail
