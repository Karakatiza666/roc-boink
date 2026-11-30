#!/usr/bin/env bash
# MC9: `<boink:port>` in a macOS template is a boink error at the tag (the macOS schema leaves
# core's port entry out: the host runs no port). Usage: run.sh <boink> <roc> <work dir>
#   Port.boink: boink emit fails with exactly port.txt. With `--target=html` it compiles (the
#   web runs ports).
set -u
boink=$1 roc=$2 work=$3
case=$(cd "$(dirname "$0")" && pwd)
rm -rf "$work"
mkdir -p "$work"
cp "$case"/*.boink "$case/app.roc" "$work/"
fail=0
got=$(cd "$work" && timeout 20 "$boink" emit Port.boink 2>&1 >/dev/null)
if [ "$got" != "$(cat "$case/port.txt")" ]; then
  echo "Port.boink: the message differs from port.txt:"
  diff <(echo "$got") "$case/port.txt"
  fail=1
fi
(cd "$work" && timeout 20 "$boink" emit --target=html Port.boink >/dev/null) || { echo "Port.boink: --target=html fails"; fail=1; }
exit $fail
