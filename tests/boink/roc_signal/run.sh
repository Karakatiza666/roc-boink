#!/usr/bin/env bash
# boink when a signal kills roc (RK1): boink prints the line that names the signal and
# exits 128 + N, as a shell does. A stand-in roc (fake_roc.sh) kills itself with SIGKILL.
# Then roc that ends with no signal before its last line: boink says it and exits 1, also when roc exits 0.
# Usage: run.sh <boink> <roc> <work dir> (scripts/boink-test.sh runs it from the repo root).
#
# | Case      | Command     | App       | roc that dies | boink path (main.zig)  |
# |-----------|-------------|-----------|---------------|------------------------|
# | check     | boink check | .boink    | check         | runRoc                 |
# | plain     | boink check | no .boink | check         | runRoc                 |
# | run       | boink run   | .boink    | run           | the `run` child        |
#
# | roc ends with | It printed | Commands                                         |
# |---------------|------------|--------------------------------------------------|
# | 0, 1 and 2    | nothing    | check and build, with a .boink and without       |
# | 0 and 1       | one report | the same, and boink shows the report             |
set -u
boink=$1 work=$3
here=$(cd "$(dirname "$0")" && pwd)
root=$(cd "$here/../../.." && pwd)
fail=0
want='boink: roc was killed by signal 9 (SIGKILL)'
rm -rf "$work"
for c in check plain run; do
	d=$work/$c
	mkdir -p "$d"
	printf 'app [Model, main] {\n\tpf: platform "%s/platforms/web/main.roc",\n\tcore: "%s/packages/core/main.roc",\n\thtml: "%s/packages/html/main.roc",\n}\n\nimport core.App\nimport T\n\nModel : T.Model\nmain = App.{ init!, view }\ninit! = T.init!\nview = T.view\n' \
		"$root" "$root" "$root" >"$d/app.roc"
	[ $c = plain ] || printf '<script lang="roc">\nimport core.Ctx\n\nModel : { n : U64 }\n\ninit! : Str, Ctx(Model) => Model\ninit! = |_flags, _ctx| { n: 1 }\n</script>\n\n<p>{n}</p>\n' >"$d/T.boink"
	sub=check die=check
	[ $c = run ] && sub=run die=run
	FAKE_ROC_DIE=$die timeout 120 "$boink" "$sub" --roc="$here/fake_roc.sh" "$d/app.roc" >"$d/out.txt" 2>&1
	code=$?
	[ $code = 137 ] && echo "PASS roc_signal: $c: exit 137" || { echo "FAIL roc_signal: $c: exit $code"; fail=1; }
	grep -qxF "$want" "$d/out.txt" && echo "PASS roc_signal: $c: the signal line" || { echo "FAIL roc_signal: $c: no signal line"; fail=1; }
	[ $fail = 0 ] || cat "$d/out.txt"
done
report='── ✗ type mismatch ─── app.roc:3:7'
for c in check plain; do
	for sub in check build; do
		for stop in 0: 1: 2: "0:$report" "1:$report"; do
			says=${stop#*:} code=${stop%%:*}
			name="$c: boink $sub, roc exits $code after ${says:-nothing}"
			out=$(FAKE_ROC_DIE= FAKE_ROC_STOP=$code FAKE_ROC_SAYS=$says timeout 120 "$boink" "$sub" --roc="$here/fake_roc.sh" --output="$work/$c/made" "$work/$c/app.roc" 2>&1)
			got=$?
			if [ $got = 1 ] && [[ $out == *"boink: roc stopped before the end of \`roc $sub\` (exit $code)"* && $out == *"${says%%:3:7}"* ]]; then
				echo "PASS roc_signal: $name"
			else
				echo "FAIL roc_signal: $name: exit $got"; echo "$out"; fail=1
			fi
		done
	done
done
exit $fail
