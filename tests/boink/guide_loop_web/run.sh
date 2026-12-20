#!/usr/bin/env bash
# K1: the web examples of docs/GUIDE.md "A loop on the web is CSS" compile. Usage: run.sh <boink> <roc> <work dir>
#   1. `--target=html` gives exactly NAME.roc and NAME.roc.map for Loading.boink and Shake.boink;
#   2. `roc check` of app_Loading.roc and app_Shake.roc (the platform of the web target).
. "$(dirname "$0")/../../../scripts/roc-env.sh"
set -u
boink=$1 roc=$2 work=$3
case=$(cd "$(dirname "$0")" && pwd)
rm -rf "$work"
mkdir -p "$work"
fail=0
for m in Loading Shake; do
  cp "$case/$m.boink" "$work/"
  (cd "$work" && timeout 20 "$boink" emit --out=. --target=html "$m.boink") || { echo "boink emit ($m) failed"; fail=1; continue; }
  for f in $m.roc $m.roc.map; do
    cmp -s "$case/$f" "$work/$f" || { echo "$f differs"; diff -u "$case/$f" "$work/$f" | head -40; fail=1; }
  done
  out=$(timeout 300 "$roc" check $ROC_LOWER "$case/app_$m.roc" 2>&1)
  if printf '%s\n' "$out" | grep -q '^No errors found'; then echo "PASS roc check app_$m.roc"; else echo "FAIL roc check app_$m.roc"; printf '%s\n' "$out" | head -40; fail=1; fi
done
exit $fail
