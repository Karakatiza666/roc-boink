#!/usr/bin/env bash
# WN8 (docs/TEMPLATES_DESIGN.md 5.13): a lazy each on the Android target (the `lazy` entry of
# packages/mobile/boink.zon): the each is the only child of a `list`. Usage: run.sh <boink> <roc> <work dir>
#   1. `--target=android` gives Rows.roc, Rows.roc.map and Rows.explain.txt, and an app whose
#      platform file is in platforms/android gives the same files (the target from the
#      platform line);
#   2. `boink check` of a copy of the case (at the same depth) finds no errors;
#   3. `roc test` of app.roc on the Android platform, over this output: the meaning of the
#      lazy each on the test host (places [0, initial)).
# The Android host (Lazy.kt, Views.kt, WN8) gives the LazyColumn an item for each place; this case checks
# the output of boink.
. "$(dirname "$0")/../../../scripts/roc-env.sh"
set -u
boink=$1 roc=$2 work=$3
case=$(cd "$(dirname "$0")" && pwd)
rm -rf "$work"
mkdir -p "$work/a" "$work/b"
cp "$case/Rows.boink" "$case/app.roc" "$work/a/"
cp "$case/Rows.boink" "$work/b/"
printf 'app [Model, main] { pf: platform "../../../platforms/android/main.roc" }\n' > "$work/b/app.roc"
fail=0
(cd "$work/a" && timeout 20 "$boink" emit --out=. --target=android Rows.boink) || { echo "boink emit Rows.boink failed"; exit 1; }
(cd "$work/b" && timeout 20 "$boink" emit --out=. Rows.boink) || { echo "boink emit Rows.boink (platform line) failed"; exit 1; }
for f in Rows.roc Rows.roc.map; do
  diff -u "$case/$f" "$work/a/$f" | head -60 || true
  cmp -s "$case/$f" "$work/a/$f" || { echo "$f differs"; fail=1; }
  cmp -s "$case/$f" "$work/b/$f" || { echo "$f differs with the platform line of platforms/android"; fail=1; }
done
if ! diff -u "$case/Rows.explain.txt" <(cd "$work/a" && timeout 20 "$boink" explain --target=android Rows.boink 2>&1); then echo "Rows.explain.txt differs"; fail=1; fi
# In the work directory, which is as deep as the case (.tmp/boink-test/<case>), so the paths
# of the app header hold.
cp "$case/Rows.boink" "$case/app.roc" "$work/"
out=$(cd "$work" && timeout 300 "$boink" check --roc="$roc" app.roc 2>&1)
if printf '%s\n' "$out" | grep -q '^No errors found'; then echo "PASS boink check"; else echo "FAIL boink check"; printf '%s\n' "$out" | tail -30; fail=1; fi
(cd "$work" && timeout 20 "$boink" emit --out=. --target=android Rows.boink) || { echo "boink emit (work) failed"; exit 1; }
out=$(timeout 300 "$roc" test $ROC_LOWER "$work/app.roc" 2>&1)
if printf '%s\n' "$out" | grep -q '^All ([0-9]*) tests passed'; then echo "PASS roc test app.roc"; else echo "FAIL roc test"; printf '%s\n' "$out" | tail -40; fail=1; fi
exit $fail
