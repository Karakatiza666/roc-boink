#!/usr/bin/env bash
# AW6.1a (docs/BOINK_TASK_WRITES.md "AW6.1a result"): `{#await}` in the view lowering (the
# DVUI schema). Usage: run.sh <boink> <roc> <work dir>
#   1. the platform line of app.roc picks the dvui schema: Loads.roc and Loads.roc.map, with
#      `Await` in a scope of its key's read set, the part views with the labels of a settled
#      part (`/@part`, a scope per text hole, handler labels), and no op list;
#   2. `boink explain` (the scope check) equals Loads.explain.txt;
#   3. `roc check` and `roc test` of app.roc (the pending awaits and the render law).
# The scripted DVUI run is loads.txt (zig build dvui-test): the starts, the settles, the
# hole calls of each event and the render law after each.
. "$(dirname "$0")/../../../scripts/roc-env.sh"
set -u
boink=$1 roc=$2 work=$3
case=$(cd "$(dirname "$0")" && pwd)
rm -rf "$work"
mkdir -p "$work"
cp "$case/Loads.boink" "$case/app.roc" "$work/"
fail=0
(cd "$work" && timeout 20 "$boink" emit --out=. Loads.boink) || { echo "boink emit failed"; exit 1; }
for f in Loads.roc Loads.roc.map; do
  diff -u "$case/$f" "$work/$f" | head -60 || true
  cmp -s "$case/$f" "$work/$f" || { echo "$f differs"; fail=1; }
done
if ! (cd "$work" && timeout 20 "$boink" explain Loads.boink) | diff -u "$case/Loads.explain.txt" - | head -40; then :; fi
(cd "$work" && timeout 20 "$boink" explain Loads.boink) | cmp -s "$case/Loads.explain.txt" - || { echo "explain differs (or the scope check failed)"; fail=1; }
out=$(timeout 300 "$roc" check $ROC_LOWER "$case/app.roc" 2>&1)
if printf '%s\n' "$out" | grep -q '^No errors found'; then echo "PASS roc check $case/app.roc"; else echo "FAIL roc check"; printf '%s\n' "$out" | head -40; fail=1; fi
if out=$(timeout 300 "$roc" test $ROC_LOWER "$case/app.roc" 2>&1) && printf '%s\n' "$out" | grep -q '^All ([0-9]*) tests passed'; then echo "PASS roc test $case/app.roc"; else echo "FAIL roc test"; printf '%s\n' "$out" | tail -40; fail=1; fi
exit $fail
