#!/usr/bin/env bash
# C11: the index of an each over a list in a slot argument in the view lowering (the DVUI
# schema). Usage: run.sh <boink> <roc> <work dir>
#   1. the platform line of app.roc picks the dvui schema: Ix.roc, Page.roc and their maps;
#   2. `boink explain` (the scope check) of each equals its .explain.txt;
#   3. `roc check` and `roc test` of app.roc (the index after a `|shape` write, the law).
# The DVUI run is the spec tests/spec/specs/slots_ix.scm (zig build spec-dvui).
. "$(dirname "$0")/../../../scripts/roc-env.sh"
set -u
boink=$1 roc=$2 work=$3
case=$(cd "$(dirname "$0")" && pwd)
rm -rf "$work"
mkdir -p "$work"
cp "$case"/*.boink "$case/app.roc" "$work/"
fail=0
for b in Ix Page; do
  (cd "$work" && timeout 20 "$boink" emit --out=. $b.boink) || { echo "boink emit $b.boink failed"; exit 1; }
  for f in $b.roc $b.roc.map; do
    diff -u "$case/$f" "$work/$f" | head -60 || true
    cmp -s "$case/$f" "$work/$f" || { echo "$f differs"; fail=1; }
  done
  if ! (cd "$work" && timeout 20 "$boink" explain $b.boink) | diff -u "$case/$b.explain.txt" - | head -40; then :; fi
  (cd "$work" && timeout 20 "$boink" explain $b.boink) | cmp -s "$case/$b.explain.txt" - || { echo "explain of $b differs (or the scope check failed)"; fail=1; }
done
out=$(timeout 300 "$roc" check $ROC_LOWER "$case/app.roc" 2>&1)
if printf '%s\n' "$out" | grep -q '^No errors found'; then echo "PASS roc check $case/app.roc"; else echo "FAIL roc check"; printf '%s\n' "$out" | head -40; fail=1; fi
if out=$(timeout 300 "$roc" test $ROC_LOWER "$case/app.roc" 2>&1) && printf '%s\n' "$out" | grep -q '^All ([0-9]*) tests passed'; then echo "PASS roc test $case/app.roc"; else echo "FAIL roc test"; printf '%s\n' "$out" | tail -40; fail=1; fi
exit $fail
