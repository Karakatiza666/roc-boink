#!/usr/bin/env bash
# LW4 (docs/TEMPLATES_DESIGN.md 5.13): a windowed list on the macOS target, the table form
# of C3 (docs/TEMPLATE_TARGETS.md T13b); Keep.boink (LW6): the same over the kept items of
# `keep_if`. Usage: run.sh <boink> <roc> <work dir>
#   1. `--target=macos` gives Foo.roc, Foo.roc.map and Foo.explain.txt of each Foo.boink, and an app whose
#      platform file is in platforms/macos gives the same files (the target from the
#      platform line);
#   2. `boink check` of a copy of the case (at the same depth) finds no errors;
#   3. `roc test` of app.roc on the macOS platform, over this output: the expects of the table form, with the
#      values of the `Mac.each_window` expects, and the parity with `Mac.each_window`.
# The adapter test (platforms/macos/engine/adapter_test.zig, zig build macos-engine-test)
# replays the op lists of Rows.roc and Keep.roc.
. "$(dirname "$0")/../../../scripts/roc-env.sh"
set -u
boink=$1 roc=$2 work=$3
case=$(cd "$(dirname "$0")" && pwd)
rm -rf "$work"
mkdir -p "$work/a" "$work/b"
cp "$case/Rows.boink" "$case/Keep.boink" "$case/app.roc" "$work/a/"
cp "$case/Rows.boink" "$case/Keep.boink" "$work/b/"
printf 'app [Model, main] { pf: platform "../../../platforms/macos/main.roc" }\n' > "$work/b/app.roc"
fail=0
for t in Rows Keep; do
  (cd "$work/a" && timeout 20 "$boink" emit --out=. --target=macos $t.boink) || { echo "boink emit $t.boink failed"; exit 1; }
  (cd "$work/b" && timeout 20 "$boink" emit --out=. $t.boink) || { echo "boink emit $t.boink (platform line) failed"; exit 1; }
  for f in $t.roc $t.roc.map; do
    diff -u "$case/$f" "$work/a/$f" | head -60 || true
    cmp -s "$case/$f" "$work/a/$f" || { echo "$f differs"; fail=1; }
    cmp -s "$case/$f" "$work/b/$f" || { echo "$f differs with the platform line of platforms/macos"; fail=1; }
  done
  if ! diff -u "$case/$t.explain.txt" <(cd "$work/a" && timeout 20 "$boink" explain --target=macos $t.boink 2>&1); then echo "$t.explain.txt differs"; fail=1; fi
done
# In the work directory, which is as deep as the case (.tmp/boink-test/<case>), so the paths
# of the app header hold: `boink check`, then `roc test` on the output of this boink (so a
# lowering change fails the expects, not only the byte compare above).
cp "$case/Rows.boink" "$case/Keep.boink" "$case/app.roc" "$work/"
out=$(cd "$work" && timeout 300 "$boink" check --roc="$roc" app.roc 2>&1)
if printf '%s\n' "$out" | grep -q '^No errors found'; then echo "PASS boink check"; else echo "FAIL boink check"; printf '%s\n' "$out" | tail -30; fail=1; fi
(cd "$work" && timeout 20 "$boink" emit --out=. --target=macos Rows.boink Keep.boink) || { echo "boink emit (work) failed"; exit 1; }
# roc test exits 0 when an expect fails: read its summary.
out=$(timeout 300 "$roc" test $ROC_LOWER "$work/app.roc" 2>&1)
if printf '%s\n' "$out" | grep -q '^All ([0-9]*) tests passed'; then echo "PASS roc test app.roc"; else echo "FAIL roc test"; printf '%s\n' "$out" | tail -40; fail=1; fi
exit $fail
