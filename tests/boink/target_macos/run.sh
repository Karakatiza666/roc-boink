#!/usr/bin/env bash
# T11 (docs/BOINK_SCHEMA.md 21): every element and every typed attribute of the macOS schema.
# Usage: run.sh <boink> <roc> <work dir>
#   1. `--target=macos` gives Gallery.roc and Gallery.roc.map, with the encoder calls
#      (`Mac.length_word(...)`, `Mac.keys_word(...)`) and the tag entries of `align` and `bezel`;
#   2. an app whose platform file is in platforms/macos (step T12) gives the same files;
#   3. `boink explain` (the scope check) and `roc check` of app.roc on the macOS platform
#      (platforms/macos/main.roc, T12): a renamed encoder, an encoder of the wrong type in
#      packages/macos/boink.zon, or a platform that does not take the op list fails here;
# An app without `ops` (`main : App(Model)`, FL1 F5) checks with roc; boink refuses it before
# roc runs (tests/boink/macos_no_ops) and the platform stops it at the start (tests/macos/no_ops).
. "$(dirname "$0")/../../../scripts/roc-env.sh"
set -u
boink=$1 roc=$2 work=$3
case=$(cd "$(dirname "$0")" && pwd)
rm -rf "$work"
mkdir -p "$work/a" "$work/b"
cp "$case/Gallery.boink" "$case/app.roc" "$work/a/"
cp "$case/Gallery.boink" "$work/b/"
printf 'app [Model, main] { pf: platform "../../../platforms/macos/main.roc" }\n' > "$work/b/app.roc"
fail=0
(cd "$work/a" && timeout 20 "$boink" emit --out=. --target=macos Gallery.boink) || { echo "boink emit failed"; exit 1; }
(cd "$work/b" && timeout 20 "$boink" emit --out=. Gallery.boink) || { echo "boink emit (platform line) failed"; exit 1; }
for f in Gallery.roc Gallery.roc.map; do
  diff -u "$case/$f" "$work/a/$f" | head -60 || true
  cmp -s "$case/$f" "$work/a/$f" || { echo "$f differs"; fail=1; }
  cmp -s "$case/$f" "$work/b/$f" || { echo "$f differs with the platform line of platforms/macos"; fail=1; }
done
(cd "$work/a" && timeout 20 "$boink" explain --target=macos Gallery.boink >/dev/null) || { echo "explain (the scope check) failed"; fail=1; }
out=$(timeout 300 "$roc" check $ROC_LOWER "$case/app.roc" 2>&1)
if printf '%s\n' "$out" | grep -q '^No errors found'; then echo "PASS roc check $case/app.roc"; else echo "FAIL roc check"; printf '%s\n' "$out" | head -40; fail=1; fi
exit $fail
