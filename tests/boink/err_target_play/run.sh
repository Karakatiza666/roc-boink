#!/usr/bin/env bash
# K1: `play:` is refused on the html, blitz and dvui targets, with a text each (REFUSED DIRECTIVE). Android, iOS (K2) and macOS (K5) have it.
# Usage: run.sh <boink> <roc> <work dir>
#   Play.boink on html and blitz, PlayDvui.boink on dvui: exactly NAME.TARGET.txt. PlayNative.boink and PlayNativeRow.boink on macos: a value that reads the model, and a table row kind. PlayMobile.boink and PlayMod.boink on android and ios: a value that reads the model, and a modifier that `play:` does not have.
set -u
boink=$1 work=$3
case=$(cd "$(dirname "$0")" && pwd)
rm -rf "$work"
mkdir -p "$work"
cp "$case"/*.boink "$work/"
fail=0
for ft in Play:html Play:blitz PlayNative:macos PlayNativeRow:macos PlayDvui:dvui PlayMobile:android PlayMobile:ios PlayMod:android PlayMod:ios; do
  f=${ft%%:*} t=${ft##*:}
  got=$(cd "$work" && timeout 20 "$boink" emit --target=$t $f.boink 2>&1 >/dev/null)
  status=$?
  [ $status -eq 1 ] || { echo "$f.boink ($t): exit $status, want 1"; fail=1; }
  if ! diff -u <(printf '%s\n' "$(cat "$case/$f.$t.txt")") <(printf '%s\n' "$got"); then echo "$f.boink ($t): messages differ"; fail=1; fi
done
exit $fail
