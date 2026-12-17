#!/usr/bin/env bash
# WN2 (docs/TEMPLATES_DESIGN.md 5.13): a lazy each on the DVUI target (the `lazy` entry of
# packages/dvui/boink.zon). Usage: run.sh <boink> <roc> <work dir>
#   1. the platform line of app.roc picks the dvui schema: Rows.roc, Rows.roc.map and
#      Rows.explain.txt (the `lazy` row), and `--target=dvui` with no app.roc gives the same
#      files;
#   2. `boink check` of a copy of the case (at the same depth) finds no errors;
#   3. `roc test` of app.roc over this output (roc test exits 0 when an expect fails: read
#      its summary).
# The DVUI host (cull.zig, WN6) mounts the rows in view of the `scroll`; this case checks
# the output of boink and its meaning on the test host (places [0, initial)). The DVUI run is
# examples/dvui_tpl/lazy (zig build dvui-tpl; the walk: zig build dvui-test-walk -Ddvui).
. "$(dirname "$0")/../../../scripts/roc-env.sh"
set -u
boink=$1 roc=$2 work=$3
case=$(cd "$(dirname "$0")" && pwd)
rm -rf "$work"
mkdir -p "$work/a" "$work/b"
cp "$case/Rows.boink" "$case/app.roc" "$work/a/"
cp "$case/Rows.boink" "$work/b/"
fail=0
(cd "$work/a" && timeout 20 "$boink" emit --out=. Rows.boink) || { echo "boink emit failed"; exit 1; }
(cd "$work/b" && timeout 20 "$boink" emit --out=. --target=dvui Rows.boink) || { echo "boink emit --target=dvui failed"; exit 1; }
for f in Rows.roc Rows.roc.map; do
  diff -u "$case/$f" "$work/a/$f" | head -60 || true
  cmp -s "$case/$f" "$work/a/$f" || { echo "$f differs"; fail=1; }
  cmp -s "$case/$f" "$work/b/$f" || { echo "--target=dvui: $f differs"; fail=1; }
done
if ! diff -u "$case/Rows.explain.txt" <(cd "$work/a" && timeout 20 "$boink" explain Rows.boink 2>&1); then echo "Rows.explain.txt differs"; fail=1; fi
cp "$case/Rows.boink" "$case/app.roc" "$work/"
out=$(cd "$work" && timeout 300 "$boink" check --roc="$roc" app.roc 2>&1)
if printf '%s\n' "$out" | grep -q '^No errors found'; then echo "PASS boink check"; else echo "FAIL boink check"; printf '%s\n' "$out" | tail -30; fail=1; fi
(cd "$work" && timeout 20 "$boink" emit --out=. Rows.boink) || { echo "boink emit (work) failed"; exit 1; }
out=$(timeout 300 "$roc" test $ROC_LOWER "$work/app.roc" 2>&1)
if printf '%s\n' "$out" | grep -q '^All ([0-9]*) tests passed'; then echo "PASS roc test app.roc"; else echo "FAIL roc test"; printf '%s\n' "$out" | tail -40; fail=1; fi
exit $fail
