#!/usr/bin/env bash
# Dev mode of the engine with no signal, as on Android and iOS (docs/MOBILE_DEV_DESIGN.md
# 2.5): the dev build of examples/macos/counter on the Linux test host, its state in a
# directory. The text of `dev-error` reaches the host at each change, and the quit file
# `dev-state.quit` saves the model and ends the app (exit 0).
#
#   scripts/dev-quit.sh EXE   EXE: the dev build (`boink build --dev-keep`) linked with the
#                             Linux test host (zig build macos-linux-test runs it)
set -u
exe=${1:?usage: scripts/dev-quit.sh EXE}
d=$(mktemp -d) pid=
trap '[ -n "$pid" ] && kill "$pid" 2>/dev/null; rm -rf "$d"' EXIT
log=$d/log
fail() { echo "[dev-quit] FAIL: $1"; sed 's/^/  /' "$log"; exit 1; }
# Wait at most 10 s for a line of the log that is $1.
want() {
	local t=0
	until grep -qxF -- "$1" "$log"; do
		[ $t -lt 100 ] || fail "no line '$1'"
		sleep 0.1
		t=$((t + 1))
	done
}
# A file of the state directory, written as boink writes it: a temporary name, then a rename.
file() { printf '%s' "$2" >"$d/tmp" && mv "$d/tmp" "$d/$1"; }

printf '%s\n' start 'click button "+"' 'dev 30000' >"$d/steps"
BOINK_DEV_STATE=$d/dev-state "$exe" "$d/steps" >"$log" 2>&1 &
pid=$!
want '> dev 30000'
file dev-error 'build failed: one'
want 'dev error [build failed: one]'
file dev-error 'two'
want 'dev error [two]'
file dev-error ''
want 'dev error []'
file dev-error 'three'
want 'dev error [three]'
rm "$d/dev-error"
t=0
until [ "$(grep -cxF 'dev error []' "$log")" = 2 ]; do
	[ $t -lt 100 ] || fail "the error stays when dev-error is gone"
	sleep 0.1
	t=$((t + 1))
done
file dev-state.quit ''
t=0
while kill -0 "$pid" 2>/dev/null; do
	[ $t -lt 100 ] || fail "the quit file did not end the app"
	sleep 0.1
	t=$((t + 1))
done
wait "$pid" || fail "exit $?"
pid=
want 'dev end'
[ -s "$d/dev-state.model" ] || fail "no model file"
grep -q '^model [0-9]' "$d/dev-state" || fail "the state file has no model line"
echo "[dev-quit] pass: dev-error reaches the host, the quit file saves the model and ends the app"
