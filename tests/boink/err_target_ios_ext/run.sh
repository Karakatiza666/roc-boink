#!/usr/bin/env bash
# A2 extension refusals: in a ios app (the platform line of app.roc), the other host's
# extension is an error at its place: a literal (Bad.boink) gives exactly messages.txt, a hole
# (Hole.boink) exactly hole.txt. With `--target=android` both compile. The language server
# test (tests/lsp) checks messages.txt as diagnostics. Usage: run.sh <boink> <roc> <work dir>
set -u
boink=$1 work=$3
case=$(cd "$(dirname "$0")" && pwd)
rm -rf "$work"
mkdir -p "$work"
cp "$case"/*.boink "$case/app.roc" "$work/"
fail=0
for t in Bad:messages Hole:hole; do
  f=${t%%:*}.boink want=${t##*:}.txt
  got=$(cd "$work" && timeout 20 "$boink" emit "$f" 2>&1 >/dev/null)
  if [ "$got" != "$(cat "$case/$want")" ]; then
    echo "$f: the message differs from $want:"
    diff <(echo "$got") "$case/$want"
    fail=1
  fi
  (cd "$work" && timeout 20 "$boink" emit --target=android "$f" >/dev/null) || { echo "$f: --target=android fails"; fail=1; }
done
exit $fail
