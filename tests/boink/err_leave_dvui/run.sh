#!/usr/bin/env bash
# RT11: Bad.boink in a DVUI app gives exactly messages.txt (the platform line of app.roc picks the
# DVUI target, which refuses `<boink:leave>` with its reason); the language server test (tests/lsp)
# checks that the same messages show as diagnostics. With `--target=html` it compiles.
# Usage: run.sh <boink> <roc> <work dir>
set -u
boink=$1 roc=$2 work=$3
case=$(cd "$(dirname "$0")" && pwd)
rm -rf "$work"
mkdir -p "$work"
cp "$case"/*.boink "$case/app.roc" "$work/"
fail=0
got=$(cd "$work" && timeout 20 "$boink" emit Bad.boink 2>&1 >/dev/null)
if [ "$got" != "$(cat "$case/messages.txt")" ]; then
  echo "Bad.boink: the message differs from messages.txt:"
  diff <(echo "$got") "$case/messages.txt"
  fail=1
fi
(cd "$work" && timeout 20 "$boink" emit --target=html Bad.boink >/dev/null) || { echo "Bad.boink: --target=html fails"; fail=1; }
exit $fail
