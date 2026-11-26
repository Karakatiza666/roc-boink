#!/usr/bin/env bash
# `boink check` of an L3 app: the label check (zig/boink/src/labels.zig).
# With an UNKNOWN LABEL in expected.txt: the output is exactly expected.txt and the exit
# code 1 (a label error stops the check before roc). Else: the output starts with
# expected.txt (the notes, or nothing), then roc checks the app with no errors.
# Usage: run.sh <boink> <roc> <work dir>
set -u
boink=$1 roc=$2 work=$3
here=$(cd "$(dirname "$0")" && pwd)
rm -rf "$work"
mkdir -p "$work"
cp "$here/app.roc" "$work/"
exp=$(cat "$here/expected.txt")
got=$(cd "$work" && timeout 300 "$boink" check --roc="$roc" app.roc 2>&1)
status=$?
if grep -q 'UNKNOWN LABEL' "$here/expected.txt"; then
  [ $status -eq 1 ] || { echo "exit $status, want 1"; printf '%s\n' "$got" | head -20; exit 1; }
  diff -u <(printf '%s\n' "$exp") <(printf '%s\n' "$got") || exit 1
else
  [ "${got:0:${#exp}}" = "$exp" ] || { echo "the notes differ"; diff -u <(printf '%s\n' "$exp") <(printf '%s\n' "$got" | head -n "$(printf '%s\n' "$exp" | wc -l)"); exit 1; }
  printf '%s\n' "$got" | grep -q '^No errors found' || { echo "roc check failed"; printf '%s\n' "$got" | tail -30; exit 1; }
fi
