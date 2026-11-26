#!/usr/bin/env bash
# T11 (docs/BOINK_SCHEMA.md 21): every element and every typed attribute of the macOS schema.
# Usage: run.sh <boink> <roc> <work dir>
#   1. `--target=macos` gives Gallery.roc and Gallery.roc.map, with the encoder calls
#      (`Mac.length_word(...)`, `Mac.keys_word(...)`) and the tag entries of `align` and `bezel`;
#   2. an app whose platform file is in platforms/macos (step T12) gives the same files;
#   3. `boink explain` (the scope check) and `roc check` of app.roc. The macOS platform is not
#      built yet (T12), so app.roc checks on the web platform: a renamed encoder, or an encoder
#      of the wrong type in packages/macos/boink.zon, fails here.
set -u
boink=$1 roc=$2 work=$3
case=$(cd "$(dirname "$0")" && pwd)
rm -rf "$work"
mkdir -p "$work/a" "$work/b"
cp "$case/Gallery.boink" "$case/app.roc" "$work/a/"
cp "$case/Gallery.boink" "$work/b/"
printf 'app [Model, init!, view] { pf: platform "../../../platforms/macos/main.roc" }\n' > "$work/b/app.roc"
fail=0
(cd "$work/a" && timeout 20 "$boink" gen --target=macos Gallery.boink) || { echo "boink gen failed"; exit 1; }
(cd "$work/b" && timeout 20 "$boink" gen Gallery.boink) || { echo "boink gen (platform line) failed"; exit 1; }
for f in Gallery.roc Gallery.roc.map; do
  diff -u "$case/$f" "$work/a/$f" | head -60 || true
  cmp -s "$case/$f" "$work/a/$f" || { echo "$f differs"; fail=1; }
  cmp -s "$case/$f" "$work/b/$f" || { echo "$f differs with the platform line of platforms/macos"; fail=1; }
done
(cd "$work/a" && timeout 20 "$boink" explain --target=macos Gallery.boink >/dev/null) || { echo "explain (the scope check) failed"; fail=1; }
out=$(timeout 300 "$roc" check "$case/app.roc" 2>&1)
if printf '%s\n' "$out" | grep -q '^No errors found'; then echo "PASS roc check $case/app.roc"; else echo "FAIL roc check"; printf '%s\n' "$out" | head -40; fail=1; fi
exit $fail
