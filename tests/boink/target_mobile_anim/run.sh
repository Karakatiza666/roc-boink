#!/usr/bin/env bash
# AN4 dual compilation: one portable template with the animation words, two mobile targets. Usage: run.sh <boink> <roc> <work dir>
#   1. `--target=android` and `--target=ios` each give exactly Shared.roc and Shared.roc.map;
#   2. an app whose platform is in platforms/android, and one in platforms/ios, gives the same;
#   3. `boink explain` (the scope check) on both targets, and `roc check` of app.roc.
. "$(dirname "$0")/../../../scripts/roc-env.sh"
set -u
boink=$1 roc=$2 work=$3
case=$(cd "$(dirname "$0")" && pwd)
rm -rf "$work"
fail=0
for t in android ios; do
  for how in flag platform; do
    d=$work/$t-$how
    mkdir -p "$d"
    cp "$case/Shared.boink" "$d/"
    args=(--out=.)
    if [ $how = flag ]; then args+=(--target=$t); else printf 'app [Model, main] { pf: platform "../../../platforms/%s/main.roc" }\n' $t > "$d/app.roc"; fi
    (cd "$d" && timeout 20 "$boink" emit "${args[@]}" Shared.boink) || { echo "boink emit ($t, $how) failed"; fail=1; continue; }
    for f in Shared.roc Shared.roc.map; do
      cmp -s "$case/$f" "$d/$f" || { echo "$f differs ($t, $how)"; diff -u "$case/$f" "$d/$f" | head -40; fail=1; }
    done
  done
  (cd "$work/$t-flag" && timeout 20 "$boink" explain --target=$t Shared.boink >/dev/null) || { echo "explain ($t) failed"; fail=1; }
done
out=$(timeout 300 "$roc" check $ROC_LOWER "$case/app.roc" 2>&1)
if printf '%s\n' "$out" | grep -q '^No errors found'; then echo "PASS roc check $case/app.roc"; else echo "FAIL roc check"; printf '%s\n' "$out" | head -40; fail=1; fi
exit $fail
