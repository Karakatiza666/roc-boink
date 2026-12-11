#!/usr/bin/env bash
# DL (docs/BOINK_SCHEMA.md 20): the label scopes and the handler labels of the view lowering
# (the DVUI schema has `.lowering = .view`). Usage: run.sh <boink> <roc> <work dir>
#   1. the platform line of app.roc picks the dvui schema: Labels.roc and Labels.roc.map, with
#      `boink_scope` around the parts and the labels after each handler's event, and no op list;
#   2. `boink explain` (the scope check) equals Labels.explain.txt (the shared set of the
#      element with 2 holes);
#   3. `roc check` of app.roc.
# The scripted DVUI run is labels.txt (zig build dvui-test): the hole calls of each event and
# the render law after each.
. "$(dirname "$0")/../../../scripts/roc-env.sh"
set -u
boink=$1 roc=$2 work=$3
case=$(cd "$(dirname "$0")" && pwd)
rm -rf "$work"
mkdir -p "$work"
cp "$case/Labels.boink" "$case/app.roc" "$work/"
fail=0
(cd "$work" && timeout 20 "$boink" emit --out=. Labels.boink) || { echo "boink emit failed"; exit 1; }
for f in Labels.roc Labels.roc.map; do
  diff -u "$case/$f" "$work/$f" | head -60 || true
  cmp -s "$case/$f" "$work/$f" || { echo "$f differs"; fail=1; }
done
if ! (cd "$work" && timeout 20 "$boink" explain Labels.boink) | diff -u "$case/Labels.explain.txt" - | head -40; then :; fi
(cd "$work" && timeout 20 "$boink" explain Labels.boink) | cmp -s "$case/Labels.explain.txt" - || { echo "explain differs (or the scope check failed)"; fail=1; }
out=$(timeout 300 "$roc" check $ROC_LOWER "$case/app.roc" 2>&1)
if printf '%s\n' "$out" | grep -q '^No errors found'; then echo "PASS roc check $case/app.roc"; else echo "FAIL roc check"; printf '%s\n' "$out" | head -40; fail=1; fi
exit $fail
