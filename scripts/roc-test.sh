#!/usr/bin/env bash
# Run `roc test` on one module. Usage: roc-test.sh <roc> <main.roc>
# roc exits 2 when there are warnings. A warning in a downloaded release
# (roc/packages/<hash>/) is not ours to fix, so it does not fail the step
# (joy-html 0.17.x shadows names on nightly-2026-11-18). Any other warning does.
# Run from the repo root.
set -u
roc=$1 src=$2
output=$("$roc" test "$src" 2>&1)
code=$?
printf '%s\n' "$output"
[ "$code" -eq 0 ] && exit 0
[ "$code" -ne 2 ] && exit "$code"
printf '%s\n' "$output" | grep -qE 'All \([0-9]+\) tests passed' || exit 1
all=$(printf '%s\n' "$output" | grep -c '^── ● ')
upstream=$(printf '%s\n' "$output" | grep -cE '^── ● .*roc/packages/[A-Za-z0-9]+/')
[ "$all" -eq "$upstream" ] || { echo "roc-test.sh: warnings in our code" >&2; exit 1; }
exit 0
