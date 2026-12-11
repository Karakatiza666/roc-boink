#!/usr/bin/env bash
# MAA3: the swap kind of the macOS schema (err_target_swap_macos). Usage: run.sh <boink> <roc> <work dir>.
# Each NAME.boink fails boink emit with exactly NAME.txt; Ok.boink compiles.
# Not a messages.txt case: those run with the html schema.
set -u
boink=$1 work=$3
case=$(cd "$(dirname "$0")" && pwd)
rm -rf "$work"
mkdir -p "$work"
cp "$case"/*.boink "$case/app.roc" "$work/"
fail=0
for b in Place Branchless NoElse Intro; do
	got=$(cd "$work" && timeout 20 "$boink" emit $b.boink 2>&1 >/dev/null)
	status=$?
	[ $status -eq 1 ] || { echo "$b.boink: exit $status, want 1"; fail=1; }
	if ! diff -u <(printf '%s\n' "$(cat "$case/$b.txt")") <(printf '%s\n' "$got"); then echo "$b.boink: messages differ"; fail=1; fi
done
(cd "$work" && timeout 20 "$boink" emit Ok.boink >Ok.roc 2>Ok.err) || { echo "Ok.boink: boink emit failed"; head -20 "$work/Ok.err"; fail=1; }
exit $fail
