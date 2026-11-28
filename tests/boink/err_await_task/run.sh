#!/usr/bin/env bash
# AWAIT TASK (docs/TEMPLATES_DESIGN.md 4.3): the one case left after AW9.2, a task that reads
# an `{#each}` item on the dvui target (the view lowering; step 9.3). Usage:
# run.sh <boink> <roc> <work dir>
#   Bad.boink: boink emit fails with exactly messages.dvui.txt (the dvui target, from the
#   platform line of app.roc). With `--target=html` it compiles: there the task binds the
#   item at its start, in a `{:then}` part too. Not a messages.txt case: tests/lsp/client.py
#   reads those with the html schema.
set -u
boink=$1 roc=$2 work=$3
case=$(cd "$(dirname "$0")" && pwd)
rm -rf "$work"
mkdir -p "$work"
cp "$case/Bad.boink" "$case/app.roc" "$work/"
fail=0
got=$(cd "$work" && timeout 20 "$boink" emit Bad.boink 2>&1 >/dev/null)
status=$?
[ $status -eq 1 ] || { echo "Bad.boink: exit $status, want 1"; fail=1; }
if ! diff -u <(printf '%s\n' "$(cat "$case/messages.dvui.txt")") <(printf '%s\n' "$got"); then echo "Bad.boink: messages differ"; fail=1; fi
(cd "$work" && timeout 20 "$boink" emit --target=html Bad.boink >/dev/null) || { echo "Bad.boink: --target=html fails"; fail=1; }
exit $fail
