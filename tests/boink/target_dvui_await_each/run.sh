#!/usr/bin/env bash
# AW6.4 (docs/BOINK_TASK_WRITES.md "AW6.4 result"): `{#await}` in the view lowering (the
# DVUI schema), an `{#each}` over a part value. Usage: run.sh <boink> <roc> <work dir>
#   1. Finds.roc and Finds.roc.map: the item accessor reads the part value by its env index,
#      the keys and item holes are in the part scope `/@part`;
#   2. `boink explain` (the scope check) equals Finds.explain.txt;
#   3. `roc check` and `roc test` of app.roc (the pending await and the render law).
. "$(dirname "$0")/../../../scripts/roc-env.sh"
set -u
boink=$1 roc=$2 work=$3
case=$(cd "$(dirname "$0")" && pwd)
rm -rf "$work"
mkdir -p "$work"
cp "$case/Finds.boink" "$case/app.roc" "$work/"
fail=0
(cd "$work" && timeout 20 "$boink" emit --out=. Finds.boink) || { echo "boink emit failed"; exit 1; }
for f in Finds.roc Finds.roc.map; do
  diff -u "$case/$f" "$work/$f" | head -60 || true
  cmp -s "$case/$f" "$work/$f" || { echo "$f differs"; fail=1; }
done
if ! (cd "$work" && timeout 20 "$boink" explain Finds.boink) | diff -u "$case/Finds.explain.txt" - | head -40; then :; fi
(cd "$work" && timeout 20 "$boink" explain Finds.boink) | cmp -s "$case/Finds.explain.txt" - || { echo "explain differs (or the scope check failed)"; fail=1; }
out=$(timeout 300 "$roc" check $ROC_LOWER "$case/app.roc" 2>&1)
if printf '%s\n' "$out" | grep -q '^No errors found'; then echo "PASS roc check $case/app.roc"; else echo "FAIL roc check"; printf '%s\n' "$out" | head -40; fail=1; fi
if out=$(timeout 300 "$roc" test $ROC_LOWER "$case/app.roc" 2>&1) && printf '%s\n' "$out" | grep -q '^All ([0-9]*) tests passed'; then echo "PASS roc test $case/app.roc"; else echo "FAIL roc test"; printf '%s\n' "$out" | tail -40; fail=1; fi
exit $fail
