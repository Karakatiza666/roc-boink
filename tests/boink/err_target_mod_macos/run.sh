#!/usr/bin/env bash
# JF4m, EV5: the macos target refuses `|prevent` except on `onwheel` and `oncontextmenu` (its
# schema's `handler_mods_on`) and takes `|stop`. Usage: run.sh <boink> <roc> <work dir>.
#   1. Mod.boink, `onclick|prevent` on a macos `<button>`: boink emit fails with exactly mod.txt,
#      the boink error MODIFIER at the bar (the AppKit controls do their action before the
#      handler gets the event, so there is no default action to prevent);
#   2. Stop.boink, `onclick|stop` and `onclick|shape|stop`: boink emit gives exactly Stop.roc
#      (mode bit 64 of the `On`, op `n` 8): the macOS host sends an event to the nearest
#      handler only, so the event already stops there.
# Not a messages.txt case: those run with the html schema.
set -u
boink=$1 roc=$2 work=$3
case=$(cd "$(dirname "$0")" && pwd)
rm -rf "$work"
mkdir -p "$work"
cp "$case/Mod.boink" "$case/Stop.boink" "$case/app.roc" "$work/"
fail=0
got=$(cd "$work" && timeout 20 "$boink" emit Mod.boink 2>&1 >/dev/null)
status=$?
[ $status -eq 1 ] || { echo "Mod.boink: exit $status, want 1"; fail=1; }
if ! diff -u <(printf '%s\n' "$(cat "$case/mod.txt")") <(printf '%s\n' "$got"); then echo "Mod.boink: messages differ"; fail=1; fi
(cd "$work" && timeout 20 "$boink" emit Stop.boink >Stop.roc 2>Stop.err)
status=$?
[ $status -eq 0 ] || { echo "Stop.boink: exit $status, want 0"; head -20 "$work/Stop.err"; fail=1; }
if ! diff -u "$case/Stop.roc" "$work/Stop.roc" | head -60; then :; fi
cmp -s "$case/Stop.roc" "$work/Stop.roc" || { echo "Stop.boink: Stop.roc differs"; fail=1; }
exit $fail
