#!/usr/bin/env bash
# DV9: `<boink:key>` in the view lowering (the DVUI schema). Usage: run.sh <boink> <roc> <work dir>
#   1. the platform line of app.roc picks the dvui schema: Keys.roc and Keys.roc.map, each
#      tag the `Sub("key", ...)` of `Dvui.on_key_down` and `Dvui.shortcut`;
#   2. `roc check` of app.roc.
# The keys are pressed by examples/dvui/keys/keys.txt (zig build dvui-test-walk -Ddvui).
. "$(dirname "$0")/../../../scripts/roc-env.sh"
set -u
boink=$1 roc=$2 work=$3
case=$(cd "$(dirname "$0")" && pwd)
rm -rf "$work"
mkdir -p "$work"
cp "$case/Keys.boink" "$case/app.roc" "$work/"
fail=0
for b in Keys; do
  (cd "$work" && timeout 20 "$boink" emit --out=. $b.boink) || { echo "boink emit $b.boink failed"; exit 1; }
  for f in $b.roc $b.roc.map; do
    diff -u "$case/$f" "$work/$f" | head -60 || true
    cmp -s "$case/$f" "$work/$f" || { echo "$f differs"; fail=1; }
  done
done
out=$(timeout 300 "$roc" check $ROC_LOWER "$case/app.roc" 2>&1)
if printf '%s\n' "$out" | grep -q '^No errors found'; then echo "PASS roc check $case/app.roc"; else echo "FAIL roc check"; printf '%s\n' "$out" | head -40; fail=1; fi
exit $fail
