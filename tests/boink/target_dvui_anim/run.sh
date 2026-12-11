#!/usr/bin/env bash
# E8d (docs/ANIMATION_ENGINES.md E8): the animation directives on the DVUI target, with the
# engine dvui.Tween of packages/dvui/boink.zon. Usage: run.sh <boink> <roc> <work dir>
#   1. the platform line of app.roc picks the dvui schema: Tweens.roc and Tweens.roc.map, with
#      the `Tween.*` calls and `import dvui.Tween`;
#   2. `boink explain` gives Tweens.explain.txt (each static row ends with `(dvui.Tween)` or
#      `(<script>)`), and it is the scope check;
#   3. `roc check` of app.roc against the DVUI platform: a wrong `call`, `arg` or engine
#      name in the schema fails here.
# No scripted run yet: the DVUI host plays the specs from E8c (examples/dvui_tpl/fade).
. "$(dirname "$0")/../../../scripts/roc-env.sh"
set -u
boink=$1 roc=$2 work=$3
case=$(cd "$(dirname "$0")" && pwd)
rm -rf "$work"
mkdir -p "$work"
cp "$case/Tweens.boink" "$case/app.roc" "$work/"
fail=0
(cd "$work" && timeout 20 "$boink" emit --out=. Tweens.boink) || { echo "boink emit failed"; exit 1; }
for f in Tweens.roc Tweens.roc.map; do
  diff -u "$case/$f" "$work/$f" | head -60 || true
  cmp -s "$case/$f" "$work/$f" || { echo "$f differs"; fail=1; }
done
if ! (cd "$work" && timeout 20 "$boink" explain Tweens.boink) | diff -u "$case/Tweens.explain.txt" -; then echo "Tweens.explain.txt differs"; fail=1; fi
out=$(timeout 300 "$roc" check $ROC_LOWER "$case/app.roc" 2>&1)
if printf '%s\n' "$out" | grep -q '^No errors found'; then echo "PASS roc check $case/app.roc"; else echo "FAIL roc check"; printf '%s\n' "$out" | head -40; fail=1; fi
exit $fail
