#!/usr/bin/env bash
# T11 (docs/BOINK_SCHEMA.md 21): every element and every typed attribute of the macOS schema.
# Usage: run.sh <boink> <roc> <work dir>
#   1. `--target=macos` gives Gallery.roc and Gallery.roc.map, with the encoder calls
#      (`Mac.length_word(...)`, `Mac.keys_word(...)`) and the tag entries of `align` and `bezel`;
#   2. an app whose platform file is in platforms/macos (step T12) gives the same files;
#   3. `boink explain` (the scope check) and `roc check` of app.roc on the macOS platform
#      (platforms/macos/main.roc, T12): a renamed encoder, an encoder of the wrong type in
#      packages/macos/boink.zon, or a platform that does not take the op list fails here;
#   4. an app without `ops` fails `roc check` on the macOS platform: the platform requires the
#      op list (decision D7), so a platform that lowers `view` again fails here.
. "$(dirname "$0")/../../../scripts/roc-env.sh"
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
out=$(timeout 300 "$roc" check $ROC_LOWER "$case/app.roc" 2>&1)
if printf '%s\n' "$out" | grep -q '^No errors found'; then echo "PASS roc check $case/app.roc"; else echo "FAIL roc check"; printf '%s\n' "$out" | head -40; fail=1; fi
root=$(cd "$case/../../.." && pwd)
mkdir -p "$work/c"
cat > "$work/c/app.roc" <<EOF
app [Model, init!, view] {
	core: "$(realpath --relative-to="$work/c" "$root/packages/core/main.roc")",
	pf: platform "$(realpath --relative-to="$work/c" "$root/platforms/macos/main.roc")",
}

import core.View
import core.Ctx

Model : {}

init! : Str, Ctx(Model) => Model
init! = |_args, _ctx| {}

view : View(Model)
view = View.text("no ops")
EOF
out=$(timeout 300 "$roc" check $ROC_LOWER "$work/c/app.roc" 2>&1)
if printf '%s\n' "$out" | grep -q 'expects your app module to expose a definition named ops'; then
  echo "PASS roc check fails for an app without ops"
else
  echo "FAIL an app without ops: want the missing definition ops"; printf '%s\n' "$out" | head -20; fail=1
fi
exit $fail
