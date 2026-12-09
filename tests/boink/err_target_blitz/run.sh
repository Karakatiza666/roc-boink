#!/usr/bin/env bash
# NV1b: `<boink:port>` (Port.boink), `<boink:url>` (Url.boink) and a literal `multiple` or a `size`
# over 1 on a `<select>` (Select.boink) in a Blitz template are boink errors at the tag or the
# attribute. With `--target=html` both compile (the web runs ports and URLs, and a select
# list box). Usage: run.sh <boink> <roc> <work dir>
#   Each file: boink emit fails with exactly its .txt (port, url, select).
set -u
boink=$1 roc=$2 work=$3
case=$(cd "$(dirname "$0")" && pwd)
rm -rf "$work"
mkdir -p "$work"
cp "$case"/*.boink "$case/app.roc" "$work/"
fail=0
for t in Port:port Url:url Select:select; do
  f=${t%%:*}.boink want=${t##*:}.txt
  got=$(cd "$work" && timeout 20 "$boink" emit "$f" 2>&1 >/dev/null)
  if [ "$got" != "$(cat "$case/$want")" ]; then
    echo "$f: the message differs from $want:"
    diff <(echo "$got") "$case/$want"
    fail=1
  fi
  (cd "$work" && timeout 20 "$boink" emit --target=html "$f" >/dev/null) || { echo "$f: --target=html fails"; fail=1; }
done
exit $fail
