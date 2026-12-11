#!/usr/bin/env bash
# AW9.3 (docs/BOINK_TASK_WRITES.md "AW9.3 result"): an `{#await}` whose task reads an
# `{#each}` item, in the view lowering (the DVUI schema). Usage: run.sh <boink> <roc> <work dir>
#   1. the platform line of app.roc picks the dvui schema: Items.roc and Items.roc.map, with
#      each row's `Await` in a scope of its key's read set (`/rows /rows.q`, the item path
#      the task reads), the start that binds the row from the call, and the nested await of
#      the `{:then}` part in the same scope;
#   2. `boink explain` (the scope check) equals Items.explain.txt;
#   3. `roc check` and `roc test` of app.roc (the keys of the pending awaits and the law).
# The scripted DVUI run is items.txt (zig build dvui-tpl): the starts, the settles, the
# hole calls of each event and the render law after each.
. "$(dirname "$0")/../../../scripts/roc-env.sh"
set -u
boink=$1 roc=$2 work=$3
case=$(cd "$(dirname "$0")" && pwd)
rm -rf "$work"
mkdir -p "$work"
cp "$case/Items.boink" "$case/app.roc" "$work/"
fail=0
(cd "$work" && timeout 20 "$boink" emit --out=. Items.boink) || { echo "boink emit failed"; exit 1; }
for f in Items.roc Items.roc.map; do
  diff -u "$case/$f" "$work/$f" | head -60 || true
  cmp -s "$case/$f" "$work/$f" || { echo "$f differs"; fail=1; }
done
if ! (cd "$work" && timeout 20 "$boink" explain Items.boink) | diff -u "$case/Items.explain.txt" - | head -40; then :; fi
(cd "$work" && timeout 20 "$boink" explain Items.boink) | cmp -s "$case/Items.explain.txt" - || { echo "explain differs (or the scope check failed)"; fail=1; }
out=$(timeout 300 "$roc" check $ROC_LOWER "$case/app.roc" 2>&1)
if printf '%s\n' "$out" | grep -q '^No errors found'; then echo "PASS roc check $case/app.roc"; else echo "FAIL roc check"; printf '%s\n' "$out" | head -40; fail=1; fi
if out=$(timeout 300 "$roc" test $ROC_LOWER "$case/app.roc" 2>&1) && printf '%s\n' "$out" | grep -q '^All ([0-9]*) tests passed'; then echo "PASS roc test $case/app.roc"; else echo "FAIL roc test"; printf '%s\n' "$out" | tail -40; fail=1; fi
exit $fail
