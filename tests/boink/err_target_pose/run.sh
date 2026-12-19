#!/usr/bin/env bash
# AN4: `pose` is a mobile attribute. The html, blitz, macos and dvui targets refuse it on any
# element, with a literal or a hole value, and name the alternative (REFUSED ATTRIBUTE).
# Usage: run.sh <boink> <roc> <work dir>
#   Pose.boink on html and blitz, PoseNative.boink on macos, PoseDvui.boink on dvui: exactly NAME.TARGET.txt.
set -u
boink=$1 work=$3
case=$(cd "$(dirname "$0")" && pwd)
rm -rf "$work"
mkdir -p "$work"
cp "$case"/*.boink "$work/"
fail=0
for ft in Pose:html Pose:blitz PoseNative:macos PoseDvui:dvui; do
  f=${ft%%:*} t=${ft##*:}
  got=$(cd "$work" && timeout 20 "$boink" emit --target=$t $f.boink 2>&1 >/dev/null)
  status=$?
  [ $status -eq 1 ] || { echo "$f.boink ($t): exit $status, want 1"; fail=1; }
  if ! diff -u <(printf '%s\n' "$(cat "$case/$f.$t.txt")") <(printf '%s\n' "$got"); then echo "$f.boink ($t): messages differ"; fail=1; fi
done
exit $fail
