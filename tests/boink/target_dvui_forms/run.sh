#!/usr/bin/env bash
# The form wiring of the DVUI schema. Usage: run.sh <boink> <roc> <work dir>
#   1. the platform line of app.roc picks the dvui schema: Forms.roc and Forms.roc.map (the
#      keys, `edit`, the touch on `blur` or on a choice's change, `invalid`, `maxlength` and
#      the focus effect of the `<form>`);
#   2. `roc check` of app.roc.
# The DVUI hosts run the wiring in examples/dvui/form/specs/invalid.scm (spec-dvui, spec-dvui-walk).
. "$(dirname "$0")/../../../scripts/roc-env.sh"
set -u
boink=$1 roc=$2 work=$3
case=$(cd "$(dirname "$0")" && pwd)
rm -rf "$work"
mkdir -p "$work"
cp "$case/Forms.boink" "$case/app.roc" "$work/"
fail=0
for b in Forms; do
  (cd "$work" && timeout 20 "$boink" emit --out=. $b.boink) || { echo "boink emit $b.boink failed"; exit 1; }
  for f in $b.roc $b.roc.map; do
    diff -u "$case/$f" "$work/$f" | head -60 || true
    cmp -s "$case/$f" "$work/$f" || { echo "$f differs"; fail=1; }
  done
done
out=$(timeout 300 "$roc" check $ROC_LOWER "$case/app.roc" 2>&1)
if printf '%s\n' "$out" | grep -q '^No errors found'; then echo "PASS roc check $case/app.roc"; else echo "FAIL roc check"; printf '%s\n' "$out" | head -40; fail=1; fi
exit $fail
