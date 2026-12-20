#!/usr/bin/env bash
# What `<progress>` refuses on the mobile targets (DESIGN-mobile-vocabulary.md, "`progress`"). Usage: run.sh <boink> <roc> <work dir>
# For each of android and ios, boink emit fails with exactly NAME.TARGET.txt on a literal `value` and `max` (TYPED ATTRIBUTE),
# a value of `indeterminate` (UNKNOWN VALUE) and an attribute of the macOS element (UNKNOWN ATTRIBUTE).
set -u
boink=$1 work=$3
case=$(cd "$(dirname "$0")" && pwd)
rm -rf "$work"
mkdir -p "$work"
cp "$case"/*.boink "$work/"
fail=0
for t in android ios; do
  for f in Value Max Flag Size; do
    got=$(cd "$work" && timeout 20 "$boink" emit --target=$t $f.boink 2>&1 >/dev/null)
    status=$?
    [ $status -eq 1 ] || { echo "$f.boink ($t): exit $status, want 1"; fail=1; }
    if ! diff -u <(printf '%s\n' "$(cat "$case/$f.$t.txt")") <(printf '%s\n' "$got"); then echo "$f.boink ($t): messages differ"; fail=1; fi
  done
done
exit $fail
