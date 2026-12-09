#!/usr/bin/env bash
# MAA2: the dvui target refuses the macOS table row kinds (`row_fade`, `row_slide`, `row_gap`) with
# a message. Usage: run.sh <boink> <roc> <work dir>. Slide.boink fails boink emit with exactly
# slide.txt, the error REFUSED KIND at the kind. Not a messages.txt case: those run with the html schema.
set -u
boink=$1 work=$3
case=$(cd "$(dirname "$0")" && pwd)
rm -rf "$work"
mkdir -p "$work"
cp "$case/Slide.boink" "$case/app.roc" "$work/"
fail=0
got=$(cd "$work" && timeout 20 "$boink" emit Slide.boink 2>&1 >/dev/null)
status=$?
[ $status -eq 1 ] || { echo "Slide.boink: exit $status, want 1"; fail=1; }
if ! diff -u <(printf '%s\n' "$(cat "$case/slide.txt")") <(printf '%s\n' "$got"); then echo "Slide.boink: messages differ"; fail=1; fi
exit $fail
