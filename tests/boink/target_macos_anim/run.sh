#!/usr/bin/env bash
# T18b (docs/TEMPLATE_TARGETS.md, docs/ANIMATION_ENGINES.md 6.4): the animation directives on the
# macOS target, with the engine macos.MacAnim of packages/macos/boink.zon. Usage: run.sh <boink> <roc> <work dir>
#   1. the platform line of app.roc picks the macos schema: Anims.roc and Anims.roc.map, with
#      the `MacAnim.*` calls and `import macos.MacAnim`;
#   2. `boink explain` gives Anims.explain.txt (each static row ends with `(macos.MacAnim)` or
#      `(<script>)`), and it is the scope check;
#   3. `roc check` of app.roc against the macOS platform: a wrong `call`, `arg` or engine
#      name in the schema fails here.
# No scripted run here: the Linux test host counts the INTRO, LEAVE, REVIVE and FLIP records
# (tests/macos/fade_tpl.steps), and the Core Animation player comes in T18c.
. "$(dirname "$0")/../../../scripts/roc-env.sh"
set -u
boink=$1 roc=$2 work=$3
case=$(cd "$(dirname "$0")" && pwd)
rm -rf "$work"
mkdir -p "$work"
cp "$case/Anims.boink" "$case/app.roc" "$work/"
fail=0
(cd "$work" && timeout 20 "$boink" emit --out=. Anims.boink) || { echo "boink emit failed"; exit 1; }
for f in Anims.roc Anims.roc.map; do
  diff -u "$case/$f" "$work/$f" | head -60 || true
  cmp -s "$case/$f" "$work/$f" || { echo "$f differs"; fail=1; }
done
if ! (cd "$work" && timeout 20 "$boink" explain Anims.boink) | diff -u "$case/Anims.explain.txt" -; then echo "Anims.explain.txt differs"; fail=1; fi
out=$(timeout 300 "$roc" check $ROC_LOWER "$case/app.roc" 2>&1)
if printf '%s\n' "$out" | grep -q '^No errors found'; then echo "PASS roc check $case/app.roc"; else echo "FAIL roc check"; printf '%s\n' "$out" | head -40; fail=1; fi
exit $fail
