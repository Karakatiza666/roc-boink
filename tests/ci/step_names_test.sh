#!/usr/bin/env bash
# The step names of scripts/ci.sh --only and --skip (CI1b): a name that is not a step, or an
# empty list, makes ci.sh exit 2 with a message that names the word and points to --list,
# before any step runs; step names, the groups blitz-cross, boink-lsp, spec-dvui and apps, comma lists and
# repeated flags pass.
# Repeated flags add to the list (CI1c).
# The skip rule (TS1): a skipped step is named in the end line, and with RELEASE_GATE=1 it fails
# the run unless it is in SKIP_ALLOWED (dvui-test-window). blitz-host skips without cargo
# (PATH without it, HOME without .cargo) and dvui-test-window without DISPLAY.
# No case runs a step: each passes --list (ci.sh prints the steps and exits), or its list holds
# no step (the bare `--only nosuchstep`) or only steps that skip, and each writes its results
# file under .tmp/.
# Every call has a 30 s time limit. Run from anywhere: bash tests/ci/step_names_test.sh
set -u
# ci.sh would run its prefetch, a medium job that waits for a slot, before any step.
export CI_NO_PREFETCH=1
ROOT=$(cd "$(dirname "$0")/../.." && pwd)
CI=$ROOT/scripts/ci.sh
W=$ROOT/.tmp/ci-step-names-test
mkdir -p "$W"
fails=0
check() { # NAME WANT-EXIT WANT-TEXT ARGS... (WANT-TEXT: grep -F pattern of the output, or "")
	local name=$1 want=$2 text=$3 got out
	shift 3
	out=$(timeout 30 "$CI" --results "$W/results.tsv" "$@" 2>&1)
	got=$?
	if [ "$got" -ne "$want" ]; then
		echo "[step-names-test] FAIL: $name: exit $got, want $want; output: $(printf '%s' "$out" | tail -n 3)"
		fails=$((fails + 1))
	elif [ -n "$text" ] && ! printf '%s\n' "$out" | grep -qF -- "$text"; then
		echo "[step-names-test] FAIL: $name: no \"$text\" in: $(printf '%s' "$out" | tail -n 3)"
		fails=$((fails + 1))
	elif printf '%s\n' "$out" | grep -qF 'all steps passed'; then
		echo "[step-names-test] FAIL: $name: a run, not a refusal: $(printf '%s' "$out" | tail -n 3)"
		fails=$((fails + 1))
	else
		echo "[step-names-test] ok: $name"
	fi
}
check "--only nosuchstep fails" 2 "--only: not a step: nosuchstep" --only nosuchstep
check "--only nosuchstep names --list" 2 "scripts/ci.sh --list" --only nosuchstep
check "--skip nosuchstep fails" 2 "--skip: not a step: nosuchstep" --skip nosuchstep --list
check "a bad name in a comma list fails" 2 "not a step: boink-test" --only pins,boink-test --list
check "every bad name is named" 2 "not a step: a1 b2" --only a1,pins,b2 --list
check "a bad name in a repeated flag fails" 2 "--skip: not a step: nosuchstep" --skip pins --skip nosuchstep --list
check "a name with a space fails" 2 "not a step: pins fmt" --only "pins fmt" --list
check "a name with a glob fails" 2 "not a step: *" --only "*" --list
check "an empty --only fails" 2 "--only needs a step name" --only "" --list
check "an --only of commas fails" 2 "--only needs a step name" --only ",," --list
check "--only with no value fails" 2 "--only needs a step name" --list --only
check "step names pass" 0 "pins" --only pins,fmt --list
check "a trailing comma passes" 0 "pins" --only pins, --list
check "repeated flags pass" 0 "pins" --only pins --only fmt --skip glue --skip apps --list
check "the group blitz-cross passes" 0 "blitz-cross-windows" --only blitz-cross --skip blitz-cross --list
check "the group boink-lsp passes" 0 "boink-lsp-1" --only boink-lsp --skip boink-lsp --list
check "a part of boink-lsp passes" 0 "boink-lsp-3" --only boink-lsp-3 --list
check "the group spec-dvui passes" 0 "spec-dvui-mutants" --only spec-dvui --skip spec-dvui --list
check "the group spec-dvui-walk passes" 0 "spec-dvui-walk-mutants" --only spec-dvui-walk --skip spec-dvui-walk --list
check "the group apps passes" 0 "apps-1" --only apps --skip apps --list
check "a part of apps passes" 0 "apps-2" --only apps-2 --list
check "a part of spec-dvui passes" 0 "spec-dvui-2" --only spec-dvui-2 --list
check "every name of --list passes" 0 "pins" --only "$("$CI" --list | paste -sd,)" --list
# skip NAME WANT-EXIT WANT-TEXT ENV-ARGS... -- ARGS...: ci.sh ARGS with `env ENV-ARGS` and no
# cargo or DISPLAY, so blitz-host and dvui-test-window skip at once. WANT-TEXT "=LINE": an
# output line equal to LINE.
nocargo_path=$(printf '%s' "$PATH" | tr ':' '\n' | while read -r d; do [ -x "$d/cargo" ] || printf '%s:' "$d"; done)
mkdir -p "$W/home"
skip() {
	local name=$1 want=$2 text=$3 envs=() got out how=-qF
	shift 3
	if [ "${text:0:1}" = = ]; then text=${text#=} how=-qxF; fi
	while [ "$1" != -- ]; do envs+=("$1"); shift; done
	shift
	out=$(env -u DISPLAY -u RELEASE_GATE HOME="$W/home" PATH="${nocargo_path%:}" ${envs[@]+"${envs[@]}"} timeout 30 "$CI" --results "$W/results.tsv" "$@" 2>&1)
	got=$?
	if [ "$got" -ne "$want" ]; then
		echo "[step-names-test] FAIL: $name: exit $got, want $want; output: $(printf '%s' "$out" | tail -n 3)"
		fails=$((fails + 1))
	elif ! printf '%s\n' "$out" | grep "$how" -- "$text"; then
		echo "[step-names-test] FAIL: $name: no \"$text\" in: $(printf '%s' "$out" | tail -n 3)"
		fails=$((fails + 1))
	else
		echo "[step-names-test] ok: $name"
	fi
}
skip "a skip is named" 0 "[ci] all steps passed; 1 skipped: blitz-host" -- --only blitz-host
skip "RELEASE_GATE=1 fails on a skip" 1 "[ci] RELEASE_GATE=1: 1 skipped step(s) fail the run: blitz-host" RELEASE_GATE=1 -- --only blitz-host
skip "RELEASE_GATE=1 allows a skip of SKIP_ALLOWED" 0 "[ci] all steps passed; 1 skipped (allowed with RELEASE_GATE=1): dvui-test-window" RELEASE_GATE=1 -- --only dvui-test-window
skip "RELEASE_GATE=1 names the allowed skip beside a refused one" 1 "1 skipped (allowed with RELEASE_GATE=1): dvui-test-window" RELEASE_GATE=1 -- --only blitz-host,dvui-test-window
# CI1c: a repeated --only or --skip adds to its list (before, the last one held).
skip "repeated --only flags add up" 0 "2 skipped: dvui-test-window, blitz-host" -- --only blitz-host --only dvui-test-window
skip "repeated --skip flags add up" 0 "=[ci] all steps passed" -- --only blitz-host,dvui-test-window --skip blitz-host --skip dvui-test-window
skip "a repeated group adds up" 0 "2 skipped: dvui-test-window, blitz-host" -- --only dvui-test-window --only blitz-host,blitz-cross --skip blitz-cross
echo "[step-names-test] $([ $fails -eq 0 ] && echo pass || echo "fail: $fails")"
[ $fails -eq 0 ]
