#!/usr/bin/env bash
# boink when a signal kills roc (RK1): boink prints the line that names the signal and
# exits 128 + N, as a shell does. A stand-in roc (fake_roc.sh) kills itself with SIGKILL.
# Usage: run.sh <boink> <roc> <work dir> (scripts/boink-test.sh runs it from the repo root).
#
# | Case      | Command     | App       | roc that dies | boink path (main.zig)  |
# |-----------|-------------|-----------|---------------|------------------------|
# | check     | boink check | .boink    | check         | runRoc                 |
# | plain     | boink check | no .boink | check         | spawnInherit           |
# | run       | boink run   | .boink    | run           | the `run` child        |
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
	[ $c = plain ] || printf '<script lang="roc">\nimport core.Ctx\n\nModel : { n : U64 }\n</script>\n\n<script module lang="roc">\ninit! : Str, Ctx(Model) => Model\ninit! = |_flags, _ctx| { n: 1 }\n</script>\n\n<p>{n}</p>\n' >"$d/T.boink"
	sub=check die=check
	[ $c = run ] && sub=run die=run
	FAKE_ROC_DIE=$die timeout 120 "$boink" "$sub" --roc="$here/fake_roc.sh" "$d/app.roc" >"$d/out.txt" 2>&1
	code=$?
	[ $code = 137 ] && echo "PASS roc_signal: $c: exit 137" || { echo "FAIL roc_signal: $c: exit $code"; fail=1; }
	grep -qxF "$want" "$d/out.txt" && echo "PASS roc_signal: $c: the signal line" || { echo "FAIL roc_signal: $c: no signal line"; fail=1; }
	[ $fail = 0 ] || cat "$d/out.txt"
done
exit $fail
