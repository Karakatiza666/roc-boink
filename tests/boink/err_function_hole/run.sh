#!/usr/bin/env bash
# A function of the script as the whole code of a text hole or a plain attribute value is the
# error FUNCTION HOLE (docs/TEMPLATES_DESIGN.md 5.5, DS3): call it, `{left(model)}`. Usage: run.sh <boink> <roc> <work dir>
#   Bare.boink `{left}` (messages.txt, also the golden of the language server), Mod.boink
#   `{left}` of a `<script module>` item, Plain.boink `title={left}`, Qual.boink `{Qual.left}`:
#   boink emit fails with exactly messages.txt, mod.txt, plain.txt, qual.txt.
#   Value.boink: a value of the script in a hole and a function in a handler compile.
set -u
boink=$1 work=$3
case=$(cd "$(dirname "$0")" && pwd)
rm -rf "$work"
mkdir -p "$work"
cp "$case"/*.boink "$work/"
fail=0
for t in Bare:messages Mod:mod Plain:plain Qual:qual; do
  tpl=${t%%:*} want=$case/${t##*:}.txt
  got=$(cd "$work" && timeout 20 "$boink" emit "$tpl.boink" 2>&1 >/dev/null)
  status=$?
  [ $status -eq 1 ] || { echo "$tpl.boink: exit $status, want 1"; fail=1; }
  if ! diff -u <(printf '%s\n' "$(cat "$want")") <(printf '%s\n' "$got"); then echo "$tpl.boink: messages differ"; fail=1; fi
done
(cd "$work" && timeout 20 "$boink" emit Value.boink >/dev/null) || { echo "Value.boink: boink emit fails"; fail=1; }
exit $fail
