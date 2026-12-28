#!/usr/bin/env bash
# `boink <command> --help` and `-h`: every command prints its usage and exits 0, with no roc,
# no app and no file (zig/boink/src/help.zig).
# Usage: run.sh <boink> <roc> <work dir> (scripts/boink-test.sh runs it from the repo root).
set -u
boink=$1 work=$3
rm -rf "$work"
mkdir -p "$work"
fail=0
bad() { printf '%s\n' "$1"; fail=1; }

for cmd in new check build test run dev emit explain site lsp migrate plugin ios-retag strip-js flavor bundle; do
	for flag in --help -h; do
		got=$(cd "$work" && ROC=/no/roc timeout 20 "$boink" "$cmd" "$flag" </dev/null 2>&1)
		status=$?
		[ $status -eq 0 ] || bad "$cmd $flag: exit $status"
		case $got in
		"usage: boink "*"$cmd"*) ;;
		*) bad "$cmd $flag: got:"$'\n'"$got" ;;
		esac
		case $got in *"cannot run"*) bad "$cmd $flag: $got" ;; esac
	done
done
[ -z "$(ls -A "$work")" ] || bad "--help made files: $(ls -A "$work")"
got=$("$boink" --help) || bad "boink --help: exit $?"
case $got in "usage: boink new "*) ;; *) bad "boink --help: got: $got" ;; esac
exit $fail
