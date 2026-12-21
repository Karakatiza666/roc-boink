#!/bin/sh
# The guided check of the window decorations (about a minute; docs/dvui/TESTING.md).
#
#   tests/dvui/manual/decor.sh [wayland|x11|server|libdecor] [--exe PATH]
#
# Opens examples/dvui/counter_l3/counter.roc (built with the window host unless --exe is given)
# and asks you, one step at a time, to drag the title bar, resize from a corner, minimize
# and bring it back from the dock, maximize and restore, and close it. Each step is
# checked from the host's window events (BOINK_LOG_WINDOW=1, decor.zig) within 30 s:
# PASS or FAIL per step, a summary, exit code 1 on any failure. Nothing is injected.
#
#   wayland   (default) Wayland, the host's own title bar (BOINK_DECOR=app)
#   x11       X11 through XWayland, the window manager's title bar
#   server    Wayland, the compositor's decorations (needs xdg-decoration: KDE, sway, ...)
#   libdecor  Wayland, the system's libdecor plugin (BOINK_DECOR=libdecor)
set -eu
ROOT=$(cd "$(dirname "$0")/../../.." && pwd)
mode=wayland
exe=
while [ $# -gt 0 ]; do
	case $1 in
	wayland | x11 | server | libdecor) mode=$1 ;;
	--exe) exe=$2; shift ;;
	*) sed -n '2,17p' "$0"; exit 2 ;;
	esac
	shift
done
mkdir -p "$ROOT/.tmp/tmp"
export TMPDIR="$ROOT/.tmp/tmp"
if [ -z "$exe" ]; then
	echo "[decor-check] building examples/dvui/counter_l3/counter.roc with the window host..."
	(cd "$ROOT" && systemd-run --user --scope --quiet -p MemoryMax=16G -p MemorySwapMax=0 timeout 600 \
		tools/zig/zig build dvui-run -Ddvui -Dapp=examples/dvui/counter_l3/counter.roc -- --boink-version > /dev/null)
	exe=$ROOT/zig-out/dvui/counter
fi
unset SDL_VIDEO_DRIVER
case $mode in
wayland) export BOINK_VIDEO=wayland BOINK_DECOR=app ;;
x11) export BOINK_VIDEO=x11 BOINK_DECOR=auto ;;
server) export BOINK_VIDEO=wayland BOINK_DECOR=server ;;
libdecor) export BOINK_VIDEO=wayland BOINK_DECOR=libdecor ;;
esac
echo "[decor-check] mode $mode: BOINK_VIDEO=$BOINK_VIDEO BOINK_DECOR=$BOINK_DECOR $exe"
exec timeout --foreground -k 5 240 python3 -I "$ROOT/tests/dvui/manual/decor_check.py" "$exe"
