#!/usr/bin/env bash
# JF4: `onclick|prevent` on a dvui `<button>` is the boink error MODIFIER at the bar: the DVUI host has no default action to prevent and no bubbling,
# so the dvui target refuses the handler modifiers `|prevent` and `|stop` (its schema's
# `handler_mods` is empty). Usage: run.sh <boink> <roc> <work dir>. Mod.boink: boink emit
# fails with exactly mod.txt. Not a messages.txt case: those run with the html schema.
set -u
boink=$1 roc=$2 work=$3
case=$(cd "$(dirname "$0")" && pwd)
rm -rf "$work"
mkdir -p "$work"
cp "$case/Mod.boink" "$case/app.roc" "$work/"
got=$(cd "$work" && timeout 20 "$boink" emit Mod.boink 2>&1 >/dev/null)
status=$?
fail=0
[ $status -eq 1 ] || { echo "Mod.boink: exit $status, want 1"; fail=1; }
if ! diff -u <(printf '%s\n' "$(cat "$case/mod.txt")") <(printf '%s\n' "$got"); then echo "Mod.boink: messages differ"; fail=1; fi
exit $fail
