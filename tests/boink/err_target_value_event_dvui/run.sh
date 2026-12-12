#!/usr/bin/env bash
# EV5: `onclick` on a value control of the target is the boink error VALUE EVENT (its schema's
# `value_events`), all reported. Usage: run.sh <boink> <roc> <work dir>. Bad.boink: boink emit
# fails with exactly bad.txt. Not a messages.txt case: those run with the html schema.
set -u
boink=$1 roc=$2 work=$3
case=$(cd "$(dirname "$0")" && pwd)
rm -rf "$work"
mkdir -p "$work"
cp "$case/Bad.boink" "$case/app.roc" "$work/"
got=$(cd "$work" && timeout 20 "$boink" emit Bad.boink 2>&1 >/dev/null)
status=$?
fail=0
[ $status -eq 1 ] || { echo "Bad.boink: exit $status, want 1"; fail=1; }
if ! diff -u <(printf '%s\n' "$(cat "$case/bad.txt")") <(printf '%s\n' "$got"); then echo "Bad.boink: messages differ"; fail=1; fi
exit $fail
