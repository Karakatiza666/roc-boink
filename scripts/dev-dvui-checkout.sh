#!/usr/bin/env bash
# `boink dev` on a DVUI app of this checkout (platforms/dvui, which builds only an archive): boink
# builds the window host, stages a platform with it (zig/boink/src/dvuidev.zig) and starts the dev
# build, which `--smoke` ends at once. No window and no display. It fetches DVUI.
#
# Usage: scripts/dev-dvui-checkout.sh <roc>. Run after `zig build boink` (BOINK: another boink).
set -u
root=$(cd "$(dirname "$0")/.." && pwd)
roc=${1:-}
[ -n "$roc" ] || { echo "usage: scripts/dev-dvui-checkout.sh <roc>" >&2; exit 2; }
roc=$(cd "$(dirname "$roc")" && pwd)/$(basename "$roc")
cd "$root"
export TMPDIR=$root/.tmp/tmp
mkdir -p "$TMPDIR"
boink=${BOINK:-$root/zig-out/bin/boink}
[ -x "$boink" ] || { echo "no $boink: run zig build boink first" >&2; exit 1; }
w=$root/.tmp/dev-dvui-checkout
log=$w/dev.log
rm -rf "$w"
mkdir -p "$w/app"
cp examples/dvui/counter/app.roc examples/dvui/counter/Counter.boink "$w/app/"

env -u DISPLAY -u WAYLAND_DISPLAY timeout 900 "$boink" dev --roc="$roc" --max-seconds=800 "$w/app/app.roc" -- --smoke >"$log" 2>&1 &
pid=$!
until grep -qE '^live 0|cannot start|build 1 failed|unknown flag' "$log" || ! kill -0 "$pid" 2>/dev/null; do sleep 0.5; done
kill "$pid" 2>/dev/null
wait "$pid" 2>/dev/null
if grep -q '\[host\] dev: on (state .*, build 1)' "$log" && grep -qx 'live 0' "$log"; then
	echo "PASS dev-dvui-checkout: the app of a checkout's platform starts in dev mode"
else
	echo "FAIL dev-dvui-checkout (log $log):"
	tail -20 "$log"
	exit 1
fi
