#!/usr/bin/env bash
# A2 line maps: `boink check --target=<t>` of app.roc in a copy of this case reports exactly
# roc-report.txt for both mobile targets: roc's type error of a typed attribute, mapped back
# to its place in Bad.boink. (Not report.txt: that generic case checks only the target of the
# platform line, android.) Usage: run.sh <boink> <roc> <work dir>
set -u
boink=$1 roc=$2 work=$3
case=$(cd "$(dirname "$0")" && pwd)
rm -rf "$work"
mkdir -p "$work"
# The copy is as deep as the case, so the app header's paths hold.
cp "$case"/Bad.boink "$case/app.roc" "$work/"
fail=0
for t in android ios; do
  got=$(cd "$work" && timeout 300 "$boink" check --target=$t --roc="$roc" app.roc 2>&1)
  status=$?
  [ $status -eq 1 ] || { echo "$t: exit $status, want 1"; fail=1; }
  if ! diff -u "$case/roc-report.txt" <(printf '%s\n' "$got" | "$case/../../../scripts/drop-repeat.sh"); then echo "$t: the report differs from roc-report.txt"; fail=1; fi
done
exit $fail
