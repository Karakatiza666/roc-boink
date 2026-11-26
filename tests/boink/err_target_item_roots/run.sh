#!/usr/bin/env bash
# T11 (docs/BOINK_SCHEMA.md 21.3): in a table element (macOS `list`), each item of an
# `{#each}` is one table row, so its body is one element. Usage: run.sh <boink> <roc> <work dir>
#   Roots.boink (an item with 2 top-level elements): boink emit fails with exactly roots.txt;
#   Block.boink (an `{#if}` at the top of an item): with block.txt (the macos target, from the
#   platform line of app.roc). With `--target=html`, `list` is not a table: Block.boink
#   compiles, and Roots.boink fails with ONE ROOT (the version 1 rule of every target, which
#   allows one element or one block in an item).
set -u
boink=$1 roc=$2 work=$3
case=$(cd "$(dirname "$0")" && pwd)
rm -rf "$work"
mkdir -p "$work"
cp "$case"/*.boink "$case/app.roc" "$work/"
fail=0
for t in Roots:roots Block:block; do
  tpl=${t%%:*} want=$case/${t##*:}.txt
  got=$(cd "$work" && timeout 20 "$boink" emit "$tpl.boink" 2>&1 >/dev/null)
  status=$?
  [ $status -eq 1 ] || { echo "$tpl.boink: exit $status, want 1"; fail=1; }
  if ! diff -u <(printf '%s\n' "$(cat "$want")") <(printf '%s\n' "$got"); then echo "$tpl.boink: messages differ"; fail=1; fi
  html=$(cd "$work" && timeout 20 "$boink" emit --target=html "$tpl.boink" 2>&1 >/dev/null)
  status=$?
  case $tpl in
  Roots) [ $status -eq 1 ] && printf '%s\n' "$html" | grep -q 'ONE ROOT' || { echo "$tpl.boink: --target=html: exit $status, want 1 with ONE ROOT"; fail=1; } ;;
  *) [ $status -eq 0 ] || { echo "$tpl.boink: --target=html fails"; fail=1; } ;;
  esac
done
exit $fail
