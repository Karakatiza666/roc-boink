#!/usr/bin/env bash
# T6 (docs/TEMPLATE_TARGETS.md 5, docs/BOINK_SCHEMA.md 17): the T2 form module, made by
# boink for the DVUI target. Usage: run.sh <boink> <roc> <work dir>
#   1. the platform line of app.roc picks the dvui schema: Form.roc and Form.roc.map;
#   2. no app.roc: the html schema; `--target=dvui` gives the same files as 1;
#   3. `--target=html` overrides the app's platform line;
#   4. `boink explain` (the scope check) and `roc check` of app.roc.
# The scripted DVUI run is form.txt (zig build dvui-test, docs/BOINK_SCHEMA.md 17.6).
. "$(dirname "$0")/../../../scripts/roc-env.sh"
set -u
boink=$1 roc=$2 work=$3
case=$(cd "$(dirname "$0")" && pwd)
rm -rf "$work"
mkdir -p "$work/app" "$work/bare"
cp "$case/Form.boink" "$case/app.roc" "$work/app/"
cp "$case/Form.boink" "$work/bare/"
fail=0
(cd "$work/app" && timeout 20 "$boink" emit --out=. Form.boink) || { echo "boink emit failed"; exit 1; }
for f in Form.roc Form.roc.map; do
  diff -u "$case/$f" "$work/app/$f" | head -60 || true
  cmp -s "$case/$f" "$work/app/$f" || { echo "the app's platform: $f differs"; fail=1; }
done
html=$(cd "$work/bare" && timeout 20 "$boink" emit Form.boink) || { echo "boink emit (no app) failed"; exit 1; }
if ! grep -q 'View.el("text_input"' <<<"$html" || ! grep -q 'Hole(13, "selected", boink_t(1))' <<<"$html"; then
  echo "no app.roc: not the html schema"; fail=1
fi
(cd "$work/bare" && timeout 20 "$boink" emit --out=. --target=dvui Form.boink) || { echo "boink emit --target=dvui failed"; exit 1; }
for f in Form.roc Form.roc.map; do cmp -s "$case/$f" "$work/bare/$f" || { echo "--target=dvui: $f differs"; fail=1; }; done
over=$(cd "$work/app" && timeout 20 "$boink" emit --target=html Form.boink) || { echo "boink emit --target=html failed"; exit 1; }
[ "$over" = "$html" ] || { echo "--target=html: not the html output"; fail=1; }
(cd "$work/app" && timeout 20 "$boink" explain Form.boink >/dev/null) || { echo "explain (the scope check) failed"; fail=1; }
out=$(timeout 300 "$roc" check $ROC_LOWER "$case/app.roc" 2>&1)
if printf '%s\n' "$out" | grep -q '^No errors found'; then echo "PASS roc check $case/app.roc"; else echo "FAIL roc check"; printf '%s\n' "$out" | head -40; fail=1; fi
exit $fail
