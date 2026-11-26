#!/usr/bin/env bash
# T7 (docs/BOINK_SCHEMA.md 18): a static value that is not one of the allowed words of a DVUI
# attribute is a boink error at the value. Usage: run.sh <boink> <roc> <work dir>
#   Word.boink: boink emit fails with exactly word.txt (no near word: the list); Near.boink:
#   with exactly near.txt (a near word: the hint). With `--target=html` both compile (HTML is
#   open). Not a messages.txt case: tests/lsp/client.py reads those with the html schema.
set -u
boink=$1 roc=$2 work=$3
case=$(cd "$(dirname "$0")" && pwd)
rm -rf "$work"
mkdir -p "$work"
cp "$case"/*.boink "$case/app.roc" "$work/"
fail=0
for t in Word:word Near:near; do
  tpl=${t%%:*} want=$case/${t##*:}.txt
  got=$(cd "$work" && timeout 20 "$boink" emit "$tpl.boink" 2>&1 >/dev/null)
  status=$?
  [ $status -eq 1 ] || { echo "$tpl.boink: exit $status, want 1"; fail=1; }
  if ! diff -u <(printf '%s\n' "$(cat "$want")") <(printf '%s\n' "$got"); then echo "$tpl.boink: messages differ"; fail=1; fi
  (cd "$work" && timeout 20 "$boink" emit --target=html "$tpl.boink" >/dev/null) || { echo "$tpl.boink: --target=html fails"; fail=1; }
done
exit $fail
