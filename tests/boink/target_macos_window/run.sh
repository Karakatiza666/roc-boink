#!/usr/bin/env bash
# LW4 (docs/TEMPLATES_DESIGN.md 5.13): a windowed list on the macOS target, the table form
# of C3 (docs/TEMPLATE_TARGETS.md T13b). Usage: run.sh <boink> <roc> <work dir>
#   1. `--target=macos` gives Rows.roc, Rows.roc.map and Rows.explain.txt, and an app whose
#      platform file is in platforms/macos gives the same files (the target from the
#      platform line);
#   2. `boink check` of a copy of the case (at the same depth) finds no errors;
#   3. `roc test` of app.roc on the macOS platform, over this output: the expects of the table form, with the
#      values of the `Mac.each_window` expects, and the parity with `Mac.each_window`.
# The adapter test (platforms/macos/engine/adapter_test.zig, zig build macos-engine-test)
# replays the op list of Rows.roc.
set -u
boink=$1 roc=$2 work=$3
case=$(cd "$(dirname "$0")" && pwd)
rm -rf "$work"
mkdir -p "$work/a" "$work/b"
cp "$case/Rows.boink" "$case/app.roc" "$work/a/"
cp "$case/Rows.boink" "$work/b/"
printf 'app [Model, init!, view] { pf: platform "../../../platforms/macos/main.roc" }\n' > "$work/b/app.roc"
fail=0
(cd "$work/a" && timeout 20 "$boink" gen --target=macos Rows.boink) || { echo "boink gen failed"; exit 1; }
(cd "$work/b" && timeout 20 "$boink" gen Rows.boink) || { echo "boink gen (platform line) failed"; exit 1; }
for f in Rows.roc Rows.roc.map; do
  diff -u "$case/$f" "$work/a/$f" | head -60 || true
  cmp -s "$case/$f" "$work/a/$f" || { echo "$f differs"; fail=1; }
  cmp -s "$case/$f" "$work/b/$f" || { echo "$f differs with the platform line of platforms/macos"; fail=1; }
done
if ! diff -u "$case/Rows.explain.txt" <(cd "$work/a" && timeout 20 "$boink" explain --target=macos Rows.boink 2>&1); then echo "Rows.explain.txt differs"; fail=1; fi
# In the work directory, which is as deep as the case (.tmp/boink-test/<case>), so the paths
# of the app header hold: `boink check`, then `roc test` on the output of this boink (so a
# lowering change fails the expects, not only the byte compare above).
cp "$case/Rows.boink" "$case/app.roc" "$work/"
out=$(cd "$work" && timeout 300 "$boink" check --roc="$roc" app.roc 2>&1)
if printf '%s\n' "$out" | grep -q '^No errors found'; then echo "PASS boink check"; else echo "FAIL boink check"; printf '%s\n' "$out" | tail -30; fail=1; fi
(cd "$work" && timeout 20 "$boink" gen --target=macos Rows.boink) || { echo "boink gen (work) failed"; exit 1; }
# roc test exits 0 when an expect fails: read its summary.
out=$(timeout 300 "$roc" test "$work/app.roc" 2>&1)
if printf '%s\n' "$out" | grep -q '^All ([0-9]*) tests passed'; then echo "PASS roc test app.roc"; else echo "FAIL roc test"; printf '%s\n' "$out" | tail -40; fail=1; fi
exit $fail
