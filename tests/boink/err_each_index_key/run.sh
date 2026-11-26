#!/usr/bin/env bash
# An `{#each}` key that reads the index is an error (docs/TEMPLATES_DESIGN.md 4.4): the keys
# hole maps the items only, so the index is not bound there, and a key by index follows the
# place, not the item. Usage: run.sh <boink> <roc> <work dir>
#   Bare.boink `(i)`, Method.boink `(i.to_str())`, Mixed.boink `(h.n + i)`: boink emit fails
#   with exactly messages.txt, method.txt, mixed.txt (EACH KEY at the use of the index).
#   messages.txt is also the golden of the language server (tests/lsp, Bare.boink: the first).
#   Field.boink `(h.i)`: a field of the item named like the index is not the index; it compiles.
set -u
boink=$1 work=$3
case=$(cd "$(dirname "$0")" && pwd)
rm -rf "$work"
mkdir -p "$work"
cp "$case"/*.boink "$work/"
fail=0
for t in Bare:messages Method:method Mixed:mixed; do
  tpl=${t%%:*} want=$case/${t##*:}.txt
  got=$(cd "$work" && timeout 20 "$boink" emit "$tpl.boink" 2>&1 >/dev/null)
  status=$?
  [ $status -eq 1 ] || { echo "$tpl.boink: exit $status, want 1"; fail=1; }
  if ! diff -u <(printf '%s\n' "$(cat "$want")") <(printf '%s\n' "$got"); then echo "$tpl.boink: messages differ"; fail=1; fi
done
(cd "$work" && timeout 20 "$boink" emit Field.boink >/dev/null) || { echo "Field.boink: boink emit fails"; fail=1; }
exit $fail
