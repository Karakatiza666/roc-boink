#!/usr/bin/env bash
# MAA2b: the macos schema's `.refused` list. Usage: run.sh <boink> <roc> <work dir>.
#   1. each of Crossfade, Css, Blur, Draw and Fold.boink (`in:crossfade` and the rest on a macos
#      `<text>`): boink emit fails with exactly NAME.txt, the error REFUSED KIND at the kind, whose
#      message names the AppKit alternative;
#   2. Own.boink, `in:blur` with a `<script>` function `blur`: the app's own name is not refused,
#      boink emit succeeds.
# Not a messages.txt case: those run with the html schema.
set -u
boink=$1 work=$3
case=$(cd "$(dirname "$0")" && pwd)
rm -rf "$work"
mkdir -p "$work"
cp "$case"/*.boink "$case/app.roc" "$work/"
fail=0
for b in Crossfade Css Blur Draw Fold; do
	got=$(cd "$work" && timeout 20 "$boink" emit $b.boink 2>&1 >/dev/null)
	status=$?
	[ $status -eq 1 ] || { echo "$b.boink: exit $status, want 1"; fail=1; }
	if ! diff -u <(printf '%s\n' "$(cat "$case/$b.txt")") <(printf '%s\n' "$got"); then echo "$b.boink: messages differ"; fail=1; fi
done
(cd "$work" && timeout 20 "$boink" emit Own.boink >Own.roc 2>Own.err) || { echo "Own.boink: boink emit failed"; head -20 "$work/Own.err"; fail=1; }
exit $fail
