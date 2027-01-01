#!/usr/bin/env bash
# `boink build` warns about a list that a name holds in a `while` loop (zig/boink/src/held.zig), at the line of the
# author's file. The roc here is a stand-in that makes nothing: the warning comes before roc runs.
# Usage: run.sh <boink> <roc> <work dir> (scripts/boink-test.sh runs it from the repo root).
#
# | Command                      | Want                                        |
# |------------------------------|---------------------------------------------|
# | build                        | a warning in the template and in the package |
# | build --opt=dev, check       | no warning: their values are right          |
# | build of a program, no template | the warning in its module, none for a file that it does not import |
set -u
boink=$1 work=$3
fail=0
title="A LIST CHANGES UNDER ITS NAME"
rm -rf "$work"
mkdir -p "$work"/{app,pkg,plain}
root=$(pwd)
printf '#!/bin/sh\necho "0 errors and 0 warnings found"\n' >"$work/roc.sh"
chmod +x "$work/roc.sh"

loop='	while $n < 2 {
		old = $bag.items
		$bag = $bag.fill()
		ctx.log!(Str.inspect(old))
		$n = $n + 1
	}'
cat >"$work/app/app.roc" <<E1
app [Model, main] {
	pf: platform "$root/platforms/web/main.roc",
	core: "$root/packages/core/main.roc",
	bags: "../pkg/main.roc",
}

import core.App
import Counter
import bags.Bag

Model : Counter.Model

main = App.start(Counter.init!, Counter.view)
E1
cat >"$work/app/Counter.boink" <<E1
<script lang="roc">
import core.Ctx
import bags.Bag

Model : { count : U64 }

init! : Str, Ctx(Model) => Model
init! = |_, ctx| {
	var \$bag = Bag.new(2)
	var \$n = 0
$loop
	{ count: 0 }
}
</script>

<button onclick={|_| count = count + 1}>{count}</button>
E1
echo 'package [Bag] {}' >"$work/pkg/main.roc"
printf 'Bag := { items : List(U64) }.{\n\trun! = |$bag, $n, ctx| {\n%s\n\t}\n}\n' "$loop" >"$work/pkg/Bag.roc"
printf 'app [main!] { pf: platform "x.roc" }\n\nimport Used\n\nmain! = Used.run!\n' >"$work/plain/app.roc"
cp "$work/pkg/Bag.roc" "$work/plain/Used.roc"
cp "$work/pkg/Bag.roc" "$work/plain/Unused.roc"

want() { # NAME WANTED_PLACES COMMAND...
	local name=$1 wanted=$2 got
	shift 2
	got=$(timeout 120 "$boink" "$@" 2>&1 | tee "$work/last.log" | grep "$title" | sed 's/.*[ /]//' | tr '\n' ' ')
	[ "$got" = "$wanted" ] && echo "PASS held_list: $name" || { echo "FAIL held_list: $name: got '$got'"; cat "$work/last.log"; fail=1; }
}
want "a template and a package" "Counter.boink:12:3 Bag.roc:4:3 " build --roc="$work/roc.sh" "$work/app/app.roc"
want "a build for dev" "" build --opt=dev --roc="$work/roc.sh" "$work/app/app.roc"
want "check" "" check --roc="$work/roc.sh" "$work/app/app.roc"
want "a program with no template" "Used.roc:4:3 " build --opt=size --roc="$work/roc.sh" "$work/plain/app.roc"
exit $fail
