#!/usr/bin/env bash
# WN2 (docs/TEMPLATES_DESIGN.md 5.13): a target whose host has no lazy hook has no `lazy` entry in
# its schema, and `lazy` there is the error LAZY TARGET: boink never gives a lazy each to a host
# that does not know op LAZY. The mobile targets (WN8) and Blitz (WN4) have none yet.
# Usage: run.sh <boink> <roc> <work dir>
#   `--target=T` on each File.boink fails with exactly T.txt. Not a messages.txt case:
#   tests/lsp/client.py reads those with the html schema.
set -u
boink=$1 work=$3
case=$(cd "$(dirname "$0")" && pwd)
rm -rf "$work"
mkdir -p "$work"
cp "$case"/*.boink "$work/"
fail=0
for t in android:Mobile ios:Mobile blitz:Blitz; do
  tpl=${t##*:} t=${t%%:*}
  got=$(cd "$work" && timeout 20 "$boink" emit --target=$t $tpl.boink 2>&1 >/dev/null)
  status=$?
  [ $status -eq 1 ] || { echo "$tpl --target=$t: exit $status, want 1"; fail=1; }
  if ! diff -u <(printf '%s\n' "$(cat "$case/$t.txt")") <(printf '%s\n' "$got"); then echo "$tpl --target=$t: messages differ"; fail=1; fi
done
exit $fail
