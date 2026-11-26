#!/usr/bin/env bash
# T8 (docs/dvui/TEMPLATES.md): `bind:value` on a DVUI element that has no bind entry is a boink
# error that names the elements with `bind:value` (before T8 the list was empty: "version 1 has
# ."). Usage: run.sh <boink> <roc> <work dir>. Bind.boink: boink emit fails with exactly bind.txt.
# Not a messages.txt case: those run with the html schema (no app.roc in the copy).
set -u
boink=$1 roc=$2 work=$3
case=$(cd "$(dirname "$0")" && pwd)
rm -rf "$work"
mkdir -p "$work"
cp "$case/Bind.boink" "$case/app.roc" "$work/"
got=$(cd "$work" && timeout 20 "$boink" emit Bind.boink 2>&1 >/dev/null)
status=$?
fail=0
[ $status -eq 1 ] || { echo "Bind.boink: exit $status, want 1"; fail=1; }
if ! diff -u <(printf '%s\n' "$(cat "$case/bind.txt")") <(printf '%s\n' "$got"); then echo "Bind.boink: messages differ"; fail=1; fi
exit $fail
