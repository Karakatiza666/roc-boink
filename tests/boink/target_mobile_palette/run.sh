#!/usr/bin/env bash
# A2, decision D4: the `palette` attribute. Usage: run.sh <boink> <roc> <work dir>
#   1. on both mobile targets, Palette.boink lowers each `palette` hole to `Mobile.palette_word`;
#   2. a text value (Static.boink) gives exactly static.txt;
#   3. roc check of app.roc on the emitted module. PENDING until slice S7 adds
#      `Mobile.palette_word` to packages/mobile/Mobile.roc: then this part runs by itself.
. "$(dirname "$0")/../../../scripts/roc-env.sh"
set -u
boink=$1 roc=$2 work=$3
case=$(cd "$(dirname "$0")" && pwd)
root=$(cd "$case/../../.." && pwd)
rm -rf "$work"
mkdir -p "$work"
cp "$case"/*.boink "$case/app.roc" "$work/"
fail=0
for t in android ios; do
  (cd "$work" && timeout 20 "$boink" emit --target=$t --out=. Palette.boink) || { echo "boink emit ($t) failed"; fail=1; continue; }
  n=$(grep -c 'Mobile.palette_word(' "$work/Palette.roc")
  [ "$n" -ge 3 ] || { echo "$t: want the palette holes through Mobile.palette_word, got $n"; fail=1; }
  got=$(cd "$work" && timeout 20 "$boink" emit --target=$t Static.boink 2>&1 >/dev/null)
  [ "$got" = "$(cat "$case/static.txt")" ] || { echo "$t: Static.boink differs from static.txt:"; diff <(echo "$got") "$case/static.txt"; fail=1; }
done
if grep -q '^[[:space:]]*palette_word :' "$root/packages/mobile/Mobile.roc"; then
  out=$(timeout 300 "$roc" check $ROC_LOWER "$work/app.roc" 2>&1)
  if printf '%s\n' "$out" | grep -q '^No errors found'; then echo "PASS roc check (palette)"; else echo "FAIL roc check (palette)"; printf '%s\n' "$out" | head -40; fail=1; fi
else
  echo "PENDING roc check (palette): Mobile.palette_word comes in slice S7"
fi
exit $fail
