#!/usr/bin/env bash
# EV5: the typed events of the DVUI schema (`.events` and `.event_values` in packages/dvui/boink.zon):
# the pointer events, clicks, wheel, hover and lock of a column, `|capture` and `|lock` on `onpointerdown`.
# Usage: run.sh <boink> <roc> <work dir>
#   1. the platform line of app.roc picks the dvui schema: Pointer.roc and Pointer.roc.map (a
#      handler is an `On(...)` hole; without the events in `.events` boink emit fails);
#   2. `boink explain` (the scope check) passes;
#   3. `roc check` of app.roc.
. "$(dirname "$0")/../../../scripts/roc-env.sh"
set -u
boink=$1 roc=$2 work=$3
case=$(cd "$(dirname "$0")" && pwd)
rm -rf "$work"
mkdir -p "$work"
cp "$case/Pointer.boink" "$case/app.roc" "$work/"
fail=0
(cd "$work" && timeout 20 "$boink" emit --out=. Pointer.boink) || { echo "boink emit failed"; exit 1; }
for f in Pointer.roc Pointer.roc.map; do
  diff -u "$case/$f" "$work/$f" | head -60 || true
  cmp -s "$case/$f" "$work/$f" || { echo "$f differs"; fail=1; }
done
(cd "$work" && timeout 20 "$boink" explain Pointer.boink >/dev/null) || { echo "explain (the scope check) failed"; fail=1; }
out=$(timeout 300 "$roc" check $ROC_LOWER "$case/app.roc" 2>&1)
if printf '%s\n' "$out" | grep -q '^No errors found'; then echo "PASS roc check $case/app.roc"; else echo "FAIL roc check"; printf '%s\n' "$out" | head -40; fail=1; fi
exit $fail
