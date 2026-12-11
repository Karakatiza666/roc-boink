#!/usr/bin/env bash
# T7 (docs/BOINK_SCHEMA.md 18): every typed attribute of the DVUI schema. Usage: run.sh <boink>
# <roc> <work dir>
#   1. the platform line of app.roc picks the dvui schema: Typed.roc and Typed.roc.map, with
#      the encoder calls (`Style.size_wire(...)`, `Color.to_wire(...)`, `U32.to_str(...)`);
#   2. `boink explain` (the scope check) and `roc check` of app.roc: a renamed encoder, or an
#      encoder of the wrong type in packages/dvui/boink.zon, fails here.
# The scripted DVUI run is typed.txt (zig build dvui-test): the host parses each value.
. "$(dirname "$0")/../../../scripts/roc-env.sh"
set -u
boink=$1 roc=$2 work=$3
case=$(cd "$(dirname "$0")" && pwd)
rm -rf "$work"
mkdir -p "$work"
cp "$case/Typed.boink" "$case/app.roc" "$work/"
fail=0
(cd "$work" && timeout 20 "$boink" emit --out=. Typed.boink) || { echo "boink emit failed"; exit 1; }
for f in Typed.roc Typed.roc.map; do
  diff -u "$case/$f" "$work/$f" | head -60 || true
  cmp -s "$case/$f" "$work/$f" || { echo "$f differs"; fail=1; }
done
(cd "$work" && timeout 20 "$boink" explain Typed.boink >/dev/null) || { echo "explain (the scope check) failed"; fail=1; }
out=$(timeout 300 "$roc" check $ROC_LOWER "$case/app.roc" 2>&1)
if printf '%s\n' "$out" | grep -q '^No errors found'; then echo "PASS roc check $case/app.roc"; else echo "FAIL roc check"; printf '%s\n' "$out" | head -40; fail=1; fi
exit $fail
