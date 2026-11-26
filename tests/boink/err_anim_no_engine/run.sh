#!/usr/bin/env bash
# E5 (docs/ANIMATION_ENGINES.md 6.2): `in:fade` on the dvui target (no animation engine) is a
# boink error with the "no engine" hint. Usage: run.sh <boink> <roc> <work dir>
#   Fade.boink: boink emit fails with exactly fade.txt (the dvui target, from the platform
#   line of app.roc). With `--target=html` it compiles (html has the core.Anim engine). Not a
#   messages.txt case: those run with the html schema.
set -u
boink=$1 work=$3
case=$(cd "$(dirname "$0")" && pwd)
rm -rf "$work"
mkdir -p "$work"
cp "$case/Fade.boink" "$case/app.roc" "$work/"
fail=0
got=$(cd "$work" && timeout 20 "$boink" emit Fade.boink 2>&1 >/dev/null)
status=$?
[ $status -eq 1 ] || { echo "Fade.boink: exit $status, want 1"; fail=1; }
if ! diff -u <(printf '%s\n' "$(cat "$case/fade.txt")") <(printf '%s\n' "$got"); then echo "Fade.boink: messages differ"; fail=1; fi
(cd "$work" && timeout 20 "$boink" emit --target=html Fade.boink >/dev/null) || { echo "Fade.boink: --target=html fails"; fail=1; }
exit $fail
