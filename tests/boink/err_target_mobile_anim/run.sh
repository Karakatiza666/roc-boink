#!/usr/bin/env bash
# AN4: what the mobile targets refuse (docs/MOBILE_ANIMATION_DESIGN.md 5.2, 5.3). Usage: run.sh <boink> <roc> <work dir>
# For each of android and ios, boink emit fails with exactly NAME.TARGET.txt on:
#   Slide.boink   `in:slide` (it changes the layout), the error REFUSED KIND;
#   Frame.boink   `<boink:frame>` (no frame subscription), the error SUBSCRIPTION;
#   Static.boink  a literal `pose="..."` (the text is made by MobileAnim.pose_word), the error TYPED ATTRIBUTE.
#   Row.boink     `animate:flip` on the row of a `<list>` (defect D4: the text), the error ROW KIND.
set -u
boink=$1 work=$3
case=$(cd "$(dirname "$0")" && pwd)
rm -rf "$work"
mkdir -p "$work"
cp "$case"/*.boink "$work/"
fail=0
for t in android ios; do
  for f in Slide Frame Static Row; do
    got=$(cd "$work" && timeout 20 "$boink" emit --target=$t $f.boink 2>&1 >/dev/null)
    status=$?
    [ $status -eq 1 ] || { echo "$f.boink ($t): exit $status, want 1"; fail=1; }
    if ! diff -u <(printf '%s\n' "$(cat "$case/$f.$t.txt")") <(printf '%s\n' "$got"); then echo "$f.boink ($t): messages differ"; fail=1; fi
  done
done
exit $fail
