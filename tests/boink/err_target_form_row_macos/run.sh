#!/usr/bin/env bash
# A `<form-row>` outside a `<form-grid>`, another element in one, and a size on a row are boink
# errors.
# Usage: run.sh <boink> <roc> <work dir>. boink emit of Bad.boink and Size.boink fails with
# exactly bad.txt and size.txt. Not a messages.txt case: those run with the html schema.
set -u
boink=$1 roc=$2 work=$3
case=$(cd "$(dirname "$0")" && pwd)
rm -rf "$work"
mkdir -p "$work"
cp "$case/Bad.boink" "$case/Size.boink" "$case/app.roc" "$work/"
fail=0
# check SOURCE MESSAGES: emit of SOURCE fails with exactly MESSAGES.
check() {
  got=$(cd "$work" && timeout 20 "$boink" emit "$1" 2>&1 >/dev/null)
  status=$?
  [ $status -eq 1 ] || { echo "$1: exit $status, want 1"; fail=1; }
  if ! diff -u <(printf '%s\n' "$(cat "$case/$2")") <(printf '%s\n' "$got"); then echo "$1: messages differ"; fail=1; fi
}
check Bad.boink bad.txt
check Size.boink size.txt
exit $fail
