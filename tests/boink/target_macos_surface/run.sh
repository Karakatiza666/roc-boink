#!/usr/bin/env bash
# macOS M19: the drawing elements of the macOS schema (`surface`, `overlay`), every typed attribute
# of them and the `shader` event.
# Usage: run.sh <boink> <roc> <work dir>
#   1. the platform line of app.roc picks the macos schema: Surface.roc and Surface.roc.map, with
#      the encoder calls (`Mac.scene_word(...)`, `Mac.overlay_vertical_word(...)`);
#   2. `boink explain` (the scope check) passes;
#   3. `roc check` of app.roc on the macOS platform: a renamed encoder, or an encoder of the
#      wrong type in packages/macos/boink.zon, fails here.
. "$(dirname "$0")/../../../scripts/roc-env.sh"
set -u
boink=$1 roc=$2 work=$3
case=$(cd "$(dirname "$0")" && pwd)
rm -rf "$work"
mkdir -p "$work"
cp "$case/Surface.boink" "$case/app.roc" "$work/"
fail=0
(cd "$work" && timeout 20 "$boink" emit --out=. Surface.boink) || { echo "boink emit failed"; exit 1; }
for f in Surface.roc Surface.roc.map; do
  diff -u "$case/$f" "$work/$f" | head -60 || true
  cmp -s "$case/$f" "$work/$f" || { echo "$f differs"; fail=1; }
done
(cd "$work" && timeout 20 "$boink" explain Surface.boink >/dev/null) || { echo "explain (the scope check) failed"; fail=1; }
out=$(timeout 300 "$roc" check $ROC_LOWER "$case/app.roc" 2>&1)
if printf '%s\n' "$out" | grep -q '^No errors found'; then echo "PASS roc check $case/app.roc"; else echo "FAIL roc check"; printf '%s\n' "$out" | head -40; fail=1; fi
exit $fail
