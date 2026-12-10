#!/usr/bin/env bash
# `boink --version` and `boink -V` (TL1): `boink <version>` on stdout, nothing on stderr, exit
# 0. The version is the `.version` of build.zig.zon, the one version text of a release.
# Usage: run.sh <boink> <roc> <work dir>
set -u
boink=$1 work=$3 fail=0
rm -rf "$work"
mkdir -p "$work"
want="boink $(sed -n 's/^    \.version = "\([^"]*\)",$/\1/p' build.zig.zon)"
[ "$want" != "boink " ] || { echo "build.zig.zon has no .version"; exit 1; }
for flag in --version -V; do
  "$boink" "$flag" >"$work/out" 2>"$work/err"
  status=$?
  if [ $status -ne 0 ] || [ "$(cat "$work/out")" != "$want" ] || [ -s "$work/err" ]; then
    echo "boink $flag: exit $status, stdout '$(cat "$work/out")', stderr '$(cat "$work/err")'; want exit 0 and '$want'"
    fail=1
  fi
done
exit $fail
