#!/usr/bin/env bash
# A2: a literal `palette` on an Android app is an error that names the element and the attribute.
# Usage: run.sh <boink> <roc> <work dir>
set -u
boink=$1 work=$3
case=$(cd "$(dirname "$0")" && pwd)
rm -rf "$work"
mkdir -p "$work"
cp "$case"/*.boink "$case/app.roc" "$work/"
got=$(cd "$work" && timeout 20 "$boink" emit Bad.boink 2>&1 >/dev/null)
if [ "$got" != "$(cat "$case/messages.txt")" ]; then
  echo "Bad.boink: the message differs from messages.txt:"
  diff <(echo "$got") "$case/messages.txt"
  exit 1
fi
