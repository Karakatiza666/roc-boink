#!/usr/bin/env bash
# AW14 (docs/BOINK_TASK_WRITES.md "AW14 result"): the write labels of a component's
# handlers, in the view lowering (the DVUI schema). Usage: run.sh <boink> <roc> <work dir>
#   1. the platform line of app.roc picks the dvui schema: Tally.roc, Board.roc and their
#      maps, with the component's handlers writing relative labels (`click n`, also in
#      its `{#if}` branch) and each use giving its write base (`Keyed("\u(2)/a", ...)`,
#      `Keyed("\u(2)/rows[].c", ...)`) in Board.roc;
#   2. `boink explain` (the scope check) equals Tally.explain.txt and Board.explain.txt;
#   3. `roc check` and `roc test` of app.roc (the writes and the law).
# The scripted DVUI run is comp.txt (zig build dvui-tpl): the hole calls of each click and
# the render law after each.
. "$(dirname "$0")/../../../scripts/roc-env.sh"
set -u
boink=$1 roc=$2 work=$3
case=$(cd "$(dirname "$0")" && pwd)
rm -rf "$work"
mkdir -p "$work"
cp "$case/Tally.boink" "$case/Board.boink" "$case/app.roc" "$work/"
fail=0
for b in Tally Board; do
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
