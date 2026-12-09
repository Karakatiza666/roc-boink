#!/usr/bin/env bash
# MAA4a: the dvui target refuses the macOS disclosure kind (`disclose`) with
# a message. Usage: run.sh <boink> <roc> <work dir>. Disclose.boink fails boink emit with exactly
# disclose.txt, the error REFUSED KIND at the kind. Not a messages.txt case: those run with the html schema.
set -u
boink=$1 work=$3
case=$(cd "$(dirname "$0")" && pwd)
rm -rf "$work"
mkdir -p "$work"
cp "$case/Disclose.boink" "$case/app.roc" "$work/"
fail=0
got=$(cd "$work" && timeout 20 "$boink" emit Disclose.boink 2>&1 >/dev/null)
status=$?
[ $status -eq 1 ] || { echo "Disclose.boink: exit $status, want 1"; fail=1; }
if ! diff -u <(printf '%s\n' "$(cat "$case/disclose.txt")") <(printf '%s\n' "$got"); then echo "Disclose.boink: messages differ"; fail=1; fi
exit $fail
