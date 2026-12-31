#!/usr/bin/env bash
# Every command that takes an app file (check, build, test, run, dev, site): with none in the
# arguments it takes `app.roc` of the working directory, else its `src/app.roc`, and says so
# first; without either file it stops with exit 2 and says so (zig/boink/src/app_path.zig).
# `plugin pin` takes the directory of the same file. A roc that prints its arguments
# stands for roc.
# Usage: run.sh <boink> <roc> <work dir> (scripts/boink-test.sh runs it from the repo root).
set -u
boink=$1 work=$3
rm -rf "$work"
mkdir -p "$work/native" "$work/web" "$work/empty" "$work/project/src" "$work/webproject/src" "$work/both/src"
printf '#!/bin/sh\necho "roc $*"\n' >"$work/roc"
chmod +x "$work/roc"
roc=$(cd "$work" && pwd)/roc
printf 'app [main!] {\n\tpf: platform "pf/main.roc",\n}\n\nmain! = |_| Ok({})\n' >"$work/native/app.roc"
printf 'app [Model, main] {\n\tpf: platform "../platforms/web/main.roc",\n}\n\nmain = {}\n' >"$work/web/app.roc"
printf 'platform "main.roc is no default"\n' >"$work/empty/main.roc"
cp "$work/native/app.roc" "$work/project/src/app.roc"
sed 's#"\.\./platforms#"../../platforms#' "$work/web/app.roc" >"$work/webproject/src/app.roc"
cp "$work/native/app.roc" "$work/both/app.roc"
cp "$work/native/app.roc" "$work/both/src/app.roc"
fail=0
bad() { printf '%s\n' "$1"; fail=1; }

# run DIR COMMAND ARG...: the output in $got, the exit in $status.
run() {
	local dir=$1
	shift
	got=$(cd "$work/$dir" && ROC=$roc timeout 60 "$boink" "$@" 2>&1)
	status=$?
}
# found CASE DIR WANT COMMAND ARG...: the note names $file and is the first line, and the output
# has WANT.
file=app.roc
found() {
	local case=$1 dir=$2 want=$3
	shift 3
	run "$dir" "$@"
	[ "${got%%$'\n'*}" = "boink $1: using $file of the working directory" ] || bad "$case: first line: ${got%%$'\n'*}"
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

# `app.roc` comes before `src/app.roc`.
found "check with both" both "roc check --specialize=yes app.roc" check

file=src/app.roc
found "check of a project" project "src/app.roc" check
found "test of a project" project "roc test --specialize=yes src/app.roc" test
found "run of a project" project "roc run --specialize=yes src/app.roc" run
found "run of a project with app arguments" project "src/app.roc -- a b" run -- a b
found "build of a project" project "src/app.roc" build
found "build of a web project" webproject "src/.boink/app/site-build/app.wasm" build
found "site of a project" project "boink: src/app.roc is not an app of the web platform" site --wasm=none.wasm
found "dev of a web project" webproject "boink dev: " dev --port=0 --max-seconds=1
rm -rf "$work/webproject/src/.boink"
# No plugin here: the runner's answer comes after the note.
run project plugin pin
[ "${got%%$'\n'*}" = "boink plugin pin: using src/app.roc of the working directory" ] || bad "plugin pin of a project: $got"

for cmd in check build test run "site --wasm=none.wasm" "dev --port=0 --max-seconds=1"; do
	# The words of $cmd are the arguments.
	run empty $cmd
	name=${cmd%% *}
	[ $status -eq 2 ] || bad "$name with no app.roc: exit $status, want 2"
	case $got in
	"boink $name: no app.roc or src/app.roc in the working directory: give the app file"$'\n'"usage: boink $name "*) ;;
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
