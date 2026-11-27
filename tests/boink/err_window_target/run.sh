#!/usr/bin/env bash
# LW3 (docs/TEMPLATES_DESIGN.md 5.13): `window=` on a target whose windowed list boink does
# not lower yet is a WINDOW TARGET error at the path. Usage: run.sh <boink> <roc> <work dir>
#   `--target=dvui` (window mode `host`, step LW5) on List.boink fails with exactly dvui.txt;
#   `--target=macos` (step LW4) on Mac.boink with exactly macos.txt. Not a messages.txt case: tests/lsp/client.py reads
#   those with the html schema.
set -u
boink=$1 work=$3
case=$(cd "$(dirname "$0")" && pwd)
rm -rf "$work"
mkdir -p "$work"
cp "$case/List.boink" "$case/Mac.boink" "$work/"
fail=0
for t in dvui:List macos:Mac; do
  tpl=${t##*:} t=${t%%:*}
  got=$(cd "$work" && timeout 20 "$boink" emit --target=$t $tpl.boink 2>&1 >/dev/null)
  status=$?
  [ $status -eq 1 ] || { echo "--target=$t: exit $status, want 1"; fail=1; }
  if ! diff -u <(printf '%s\n' "$(cat "$case/$t.txt")") <(printf '%s\n' "$got"); then echo "--target=$t: messages differ"; fail=1; fi
done
exit $fail
