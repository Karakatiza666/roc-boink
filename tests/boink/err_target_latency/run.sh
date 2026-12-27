#!/usr/bin/env bash
# `latency` is an attribute of `<window>` only (the DVUI target, by the platform line of
# app.roc). The language server test (tests/lsp) checks messages.txt as diagnostics.
# Usage: run.sh <boink> <roc> <work dir>
set -u
boink=$1 work=$3
case=$(cd "$(dirname "$0")" && pwd)
rm -rf "$work"
mkdir -p "$work"
cp "$case"/*.boink "$case/app.roc" "$work/"
got=$(cd "$work" && timeout 20 "$boink" emit B.boink 2>&1 >/dev/null)
[ "$got" = "$(cat "$case/messages.txt")" ] || { echo "the message differs:"; diff <(echo "$got") "$case/messages.txt"; exit 1; }
