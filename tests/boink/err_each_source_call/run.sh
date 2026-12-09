#!/usr/bin/env bash
# An `{#each}` over a call of a script function is the error EACH SOURCE with a hint to filter the
# list (docs/TEMPLATES_DESIGN.md 4.4, DS3). Usage: run.sh <boink> <roc> <work dir>
#   Fn.boink `shown(model)` (messages.txt, also the golden of the language server), Qual.boink
#   `Qual.shown(model)` of `<script module>`: boink emit fails with exactly messages.txt, qual.txt.
#   Plain.boink `List.reverse(todos)`: the same error with no hint (plain.txt).
set -u
boink=$1 work=$3
case=$(cd "$(dirname "$0")" && pwd)
rm -rf "$work"
mkdir -p "$work"
cp "$case"/*.boink "$work/"
fail=0
for t in Fn:messages Qual:qual Plain:plain; do
  tpl=${t%%:*} want=$case/${t##*:}.txt
  got=$(cd "$work" && timeout 20 "$boink" emit "$tpl.boink" 2>&1 >/dev/null)
  status=$?
  [ $status -eq 1 ] || { echo "$tpl.boink: exit $status, want 1"; fail=1; }
  if ! diff -u <(printf '%s\n' "$(cat "$want")") <(printf '%s\n' "$got"); then echo "$tpl.boink: messages differ"; fail=1; fi
done
exit $fail
