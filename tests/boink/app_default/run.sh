#!/usr/bin/env bash
# Every command that takes an app file (check, build, test, run, dev, site): with none in the
# arguments it takes `app.roc` of the working directory and says so first; without that file it
# stops with exit 2 and says so (zig/boink/src/app_path.zig). A roc that prints its arguments
# stands for roc.
# Usage: run.sh <boink> <roc> <work dir> (scripts/boink-test.sh runs it from the repo root).
set -u
boink=$1 work=$3
rm -rf "$work"
mkdir -p "$work/native" "$work/web" "$work/empty"
printf '#!/bin/sh\necho "roc $*"\n' >"$work/roc"
chmod +x "$work/roc"
roc=$(cd "$work" && pwd)/roc
printf 'app [main!] {\n\tpf: platform "pf/main.roc",\n}\n\nmain! = |_| Ok({})\n' >"$work/native/app.roc"
printf 'app [Model, main] {\n\tpf: platform "../platforms/web/main.roc",\n}\n\nmain = {}\n' >"$work/web/app.roc"
printf 'platform "main.roc is no default"\n' >"$work/empty/main.roc"
fail=0
bad() { printf '%s\n' "$1"; fail=1; }

# run DIR COMMAND ARG...: the output in $got, the exit in $status.
run() {
	local dir=$1
	shift
	got=$(cd "$work/$dir" && ROC=$roc timeout 60 "$boink" "$@" 2>&1)
	status=$?
}
# found CASE DIR WANT COMMAND ARG...: the note is the first line, and the output has WANT.
found() {
	local case=$1 dir=$2 want=$3
	shift 3
	run "$dir" "$@"
	[ "${got%%$'\n'*}" = "boink $1: using app.roc of the working directory" ] || bad "$case: first line: ${got%%$'\n'*}"
	case $got in *"$want"*) ;; *) bad "$case: no '$want' in (exit $status):"$'\n'"$got" ;; esac
}

found check native "app.roc" check
found test native "roc test --specialize=yes app.roc" test
found run native "roc run --specialize=yes app.roc" run
found "run with app arguments" native "app.roc -- a b" run -- a b
found build native "app.roc" build
found "build of a web app" web "site-build/app.wasm" build
found site native "boink: app.roc is not an app of the web platform" site --wasm=none.wasm
found dev web "boink dev: " dev --port=0 --max-seconds=1
rm -rf "$work/web/.boink"

for cmd in check build test run "site --wasm=none.wasm" "dev --port=0 --max-seconds=1"; do
	# The words of $cmd are the arguments.
	run empty $cmd
	name=${cmd%% *}
	[ $status -eq 2 ] || bad "$name with no app.roc: exit $status, want 2"
	case $got in
	"boink $name: no app.roc in the working directory: give the app file"$'\n'"usage: boink $name "*) ;;
	*) bad "$name with no app.roc: got:"$'\n'"$got" ;;
	esac
done
[ ! -e "$work/empty/.boink" ] || bad "with no app.roc a command made .boink/"

# An app file of the arguments: no note. `--help` needs no app, and roc's help follows boink's.
run native check app.roc
case $got in *"of the working directory"*) bad "check app.roc: a note: $got" ;; esac
run empty build --help
case $got in "usage: boink check|build|test|run "*"roc build --help") ;; *) bad "build --help: got: $got" ;; esac
exit $fail
