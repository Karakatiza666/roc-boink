#!/usr/bin/env bash
# AW6.3d (docs/BOINK_TASK_WRITES.md "AW6.3 result"): an `{#await}` in a component, in the
# view lowering (the DVUI schema). Usage: run.sh <boink> <roc> <work dir>
#   1. the platform line of app.roc picks the dvui schema: Child.roc, Parent.roc and their
#      maps, with the component's start a function of `scope, props` (one per use), its
#      parts reading all, and each use in a label scope of its place in Parent.roc;
#   2. `boink explain` (the scope check) equals Child.explain.txt and Parent.explain.txt;
#   3. `roc check` and `roc test` of app.roc (the keys of the pending awaits and the law).
# The scripted DVUI run is comps.txt (zig build dvui-tpl): the starts, the settles, the
# hole calls of each event and the render law after each.
. "$(dirname "$0")/../../../scripts/roc-env.sh"
set -u
boink=$1 roc=$2 work=$3
case=$(cd "$(dirname "$0")" && pwd)
rm -rf "$work"
mkdir -p "$work"
cp "$case/Child.boink" "$case/Parent.boink" "$case/app.roc" "$work/"
fail=0
for b in Child Parent; do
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
