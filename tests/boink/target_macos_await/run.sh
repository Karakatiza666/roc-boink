#!/usr/bin/env bash
# macOS M10 (AW6 step 6.5b): `{#await}` on the macOS schema (op 17 in the op list, the settle argument of `ops`): the
#      default key, a nested `key=` await in a `{:then}` part, a `{:catch}` part, the short form.
# Usage: run.sh <boink> <roc> <work dir>
#   1. the platform line of app.roc picks the macos schema: Loads.roc and Loads.roc.map;
#   2. `boink explain` (the scope check) equals Loads.explain.txt;
#   3. `roc check` and `roc test` of app.roc on the macOS platform (its `ops` settle lowers
#      the part and hands the table to `Host.settle!`; the expects mount the pending parts
#      and check the render law).
# The tasks and settles run on the Linux test host: tests/macos/search.steps (examples/macos/search_tpl).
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
if ! (cd "$work" && timeout 20 "$boink" explain Loads.boink) | diff -u "$case/Loads.explain.txt" -; then echo "Loads.explain.txt differs (or the scope check failed)"; fail=1; fi
out=$(timeout 300 "$roc" check $ROC_LOWER "$case/app.roc" 2>&1)
if printf '%s\n' "$out" | grep -q '^No errors found'; then echo "PASS roc check $case/app.roc"; else echo "FAIL roc check"; printf '%s\n' "$out" | head -40; fail=1; fi
if out=$(timeout 300 "$roc" test $ROC_LOWER "$case/app.roc" 2>&1) && printf '%s\n' "$out" | grep -q '^All ([0-9]*) tests passed'; then echo "PASS roc test $case/app.roc"; else echo "FAIL roc test"; printf '%s\n' "$out" | tail -40; fail=1; fi
exit $fail
