#!/usr/bin/env bash
# `boink dev` with no app file takes `app.roc` of the working directory and builds it; without
# that file it stops with exit 2 and says so.
# Usage: run.sh <boink> <roc> <work dir> (scripts/boink-test.sh runs it from the repo root; the
# work dir is four levels deep with the app copy in it).
set -u
boink=$1 roc=$2 work=$3
rm -rf "$work"
mkdir -p "$work/todomvc" "$work/empty"
# The copy is four levels deep: each relative path of its header gets ../../.
sed 's#"\.\./#"../../../#g' examples/todomvc_l3/app.roc >"$work/todomvc/app.roc"
fail=0

got=$(cd "$work/todomvc" && timeout 300 "$boink" dev --roc="$roc" --port=0 --max-seconds=1 2>&1)
status=$?
first=${got%%$'\n'*}
[ $status -eq 0 ] || { echo "with app.roc: exit $status, want 0"; fail=1; }
[ "$first" = "boink dev: using app.roc of the working directory" ] || { echo "with app.roc: first line: $first"; fail=1; }
case $got in *"build 1 ok"*) ;; *) echo "with app.roc: no build"; fail=1 ;; esac
[ $fail -eq 0 ] || printf '%s\n' "$got" | tail -40

got=$(cd "$work/empty" && timeout 20 "$boink" dev --port=0 --max-seconds=1 2>&1)
status=$?
[ $status -eq 2 ] || { echo "no app.roc: exit $status, want 2"; fail=1; }
case $got in
"boink dev: no app.roc or src/app.roc in the working directory: give the app file"$'\n'"usage: boink dev "*) ;;
*) printf 'no app.roc: got\n%s\n' "$got"; fail=1 ;;
esac
[ ! -e "$work/empty/.boink" ] || { echo "no app.roc: boink dev made .boink/"; fail=1; }
exit $fail
