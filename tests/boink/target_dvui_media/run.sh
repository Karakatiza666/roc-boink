#!/usr/bin/env bash
# DV6: `<boink:media>` in the view lowering (the DVUI schema). Usage: run.sh <boink> <roc> <work dir>
#   1. the platform line of app.roc picks the dvui schema: Media.roc and Media.roc.map, each
#      feature a `Sub("media", ...)` of the wire of html's `Html.on_scheme`;
#   2. `roc check` of app.roc.
# The scripted DVUI run is media.txt (zig build dvui-tpl): one turn at the mount and one for
# each change, on the headless host.
. "$(dirname "$0")/../../../scripts/roc-env.sh"
set -u
boink=$1 roc=$2 work=$3
case=$(cd "$(dirname "$0")" && pwd)
rm -rf "$work"
mkdir -p "$work"
cp "$case/Media.boink" "$case/app.roc" "$work/"
fail=0
for b in Media; do
  (cd "$work" && timeout 20 "$boink" emit --out=. $b.boink) || { echo "boink emit $b.boink failed"; exit 1; }
  for f in $b.roc $b.roc.map; do
    diff -u "$case/$f" "$work/$f" | head -60 || true
    cmp -s "$case/$f" "$work/$f" || { echo "$f differs"; fail=1; }
  done
done
out=$(timeout 300 "$roc" check $ROC_LOWER "$case/app.roc" 2>&1)
if printf '%s\n' "$out" | grep -q '^No errors found'; then echo "PASS roc check $case/app.roc"; else echo "FAIL roc check"; printf '%s\n' "$out" | head -40; fail=1; fi
exit $fail
