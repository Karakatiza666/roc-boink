#!/usr/bin/env bash
# WN2 (docs/TEMPLATES_DESIGN.md 5.13): a lazy each keeps the place checks of the schema's `lazy`
# entry: on dvui its parent is a `scroll`, or a `column` or `row` that is the only child of a
# `scroll`; on macos it is the only child of a `list` or `tiles`, so an `outline` refuses it. Usage: run.sh <boink> <roc> <work dir>
#   `--target=T` on each File.boink fails with exactly File.txt. Not a messages.txt case:
#   tests/lsp/client.py reads those with the html schema.
set -u
boink=$1 work=$3
case=$(cd "$(dirname "$0")" && pwd)
rm -rf "$work"
mkdir -p "$work"
cp "$case"/*.boink "$work/"
fail=0
for t in dvui:Dvui macos:Mac dvui:DvuiColumn macos:Outline; do
  tpl=${t##*:} t=${t%%:*}
  got=$(cd "$work" && timeout 20 "$boink" emit --target=$t $tpl.boink 2>&1 >/dev/null)
  status=$?
  [ $status -eq 1 ] || { echo "$tpl --target=$t: exit $status, want 1"; fail=1; }
  if ! diff -u <(printf '%s\n' "$(cat "$case/$tpl.txt")") <(printf '%s\n' "$got"); then echo "$tpl --target=$t: messages differ"; fail=1; fi
done
exit $fail
