#!/usr/bin/env bash
# MAA3: the dvui target refuses the macOS swap kind (`swap`) with
# a message. Usage: run.sh <boink> <roc> <work dir>. Swap.boink fails boink emit with exactly
# swap.txt, the error REFUSED KIND at the kind. Not a messages.txt case: those run with the html schema.
set -u
boink=$1 work=$3
case=$(cd "$(dirname "$0")" && pwd)
rm -rf "$work"
mkdir -p "$work"
cp "$case/Swap.boink" "$case/app.roc" "$work/"
fail=0
got=$(cd "$work" && timeout 20 "$boink" emit Swap.boink 2>&1 >/dev/null)
status=$?
[ $status -eq 1 ] || { echo "Swap.boink: exit $status, want 1"; fail=1; }
if ! diff -u <(printf '%s\n' "$(cat "$case/swap.txt")") <(printf '%s\n' "$got"); then echo "Swap.boink: messages differ"; fail=1; fi
exit $fail
