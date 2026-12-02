#!/usr/bin/env bash
# AX4 (docs/BOINK_SCHEMA.md 21.4): `label` on an asset-image and on a surface is a boink error
# at its line. Usage: run.sh <boink> <roc> <work dir>
#   boink emit fails with exactly image.txt and surface.txt (the macos target, from the platform
#   line of app.roc), and passes with `aria-label` in its place.
set -u
boink=$1 roc=$2 work=$3
case=$(cd "$(dirname "$0")" && pwd)
rm -rf "$work"
mkdir -p "$work/ok"
cp "$case"/*.boink "$case/app.roc" "$work/"
fail=0
for t in Image:image Surface:surface; do
  tpl=${t%%:*} want=$case/${t##*:}.txt
  got=$(cd "$work" && timeout 20 "$boink" emit "$tpl.boink" 2>&1 >/dev/null)
  status=$?
  [ $status -eq 1 ] || { echo "$tpl.boink: exit $status, want 1"; fail=1; }
  if ! diff -u <(printf '%s\n' "$(cat "$want")") <(printf '%s\n' "$got"); then echo "$tpl.boink: messages differ"; fail=1; fi
  sed 's/ label=/ aria-label=/' "$case/$tpl.boink" > "$work/ok/$tpl.boink"
  (cd "$work/ok" && timeout 20 "$boink" emit --target=macos "$tpl.boink" >/dev/null) || { echo "$tpl.boink: aria-label fails"; fail=1; }
done
exit $fail
