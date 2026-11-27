#!/usr/bin/env bash
# LW5 (docs/TEMPLATES_DESIGN.md 5.13): on the dvui target (window mode `host`) a windowed
# each keeps the place checks of the schema's `window` entry: its parent is a `scroll`, a
# `column` or a `row`. Usage: run.sh <boink> <roc> <work dir>
#   `--target=dvui` on List.boink (the each in a `window`) fails with exactly dvui.txt. Not a
#   messages.txt case: tests/lsp/client.py reads those with the html schema.
set -u
boink=$1 work=$3
case=$(cd "$(dirname "$0")" && pwd)
rm -rf "$work"
mkdir -p "$work"
cp "$case/List.boink" "$work/"
fail=0
for t in dvui:List; do
  tpl=${t##*:} t=${t%%:*}
  got=$(cd "$work" && timeout 20 "$boink" emit --target=$t $tpl.boink 2>&1 >/dev/null)
  status=$?
  [ $status -eq 1 ] || { echo "--target=$t: exit $status, want 1"; fail=1; }
  if ! diff -u <(printf '%s\n' "$(cat "$case/$t.txt")") <(printf '%s\n' "$got"); then echo "--target=$t: messages differ"; fail=1; fi
done
exit $fail
