#!/usr/bin/env bash
# IT1: the pattern of an `{#each}` binds every item: a pattern that can fail to match (a tag, a
# list, a literal, `as`), a name bound twice, and a pattern with `keep_if` are errors.
# Usage: run.sh <boink> <roc> <work dir>
#   X.boink gives exactly X.txt: `boink emit X.boink` fails (exit 1) with it.
set -u
boink=$1 work=$3
case=$(cd "$(dirname "$0")" && pwd)
rm -rf "$work"
mkdir -p "$work"
cp "$case"/*.boink "$work/"
fail=0
for f in "$case"/*.boink; do
  tpl=$(basename "$f" .boink) want=$case/$(basename "$f" .boink).txt
  got=$(cd "$work" && timeout 20 "$boink" emit "$tpl.boink" 2>&1 >/dev/null)
  status=$?
  [ $status -eq 1 ] || { echo "$tpl.boink: exit $status, want 1"; fail=1; }
  if ! diff -u <(printf '%s\n' "$(cat "$want")") <(printf '%s\n' "$got"); then echo "$tpl.boink: messages differ"; fail=1; fi
done
exit $fail
