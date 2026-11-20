#!/bin/sh
# The guided check of the window decorations (about a minute; docs/desktop/TESTING.md).
#
#   tests/desktop/manual/decor.sh [wayland|x11|server|libdecor] [--exe PATH]
#
# Opens examples/desktop/counter.roc (built with the window host unless --exe is given)
# and asks you, one step at a time, to drag the title bar, resize from a corner, minimize
# and bring it back from the dock, maximize and restore, and close it. Each step is
# checked from the host's window events (SHP_LOG_WINDOW=1, decor.zig) within 30 s:
# PASS or FAIL per step, a summary, exit code 1 on any failure. Nothing is injected.
#
#   wayland   (default) Wayland, the host's own title bar (SHP_DECOR=app)
#   x11       X11 through XWayland, the window manager's title bar
#   server    Wayland, the compositor's decorations (needs xdg-decoration: KDE, sway, ...)
#   libdecor  Wayland, the system's libdecor plugin (SHP_DECOR=libdecor)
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
	echo "[decor-check] building examples/desktop/counter.roc with the window host..."
	(cd "$ROOT" && systemd-run --user --scope --quiet -p MemoryMax=16G -p MemorySwapMax=0 timeout 600 \
		tools/zig/zig build desktop-run -Ddesktop -Dapp=examples/desktop/counter.roc -- --shp-version > /dev/null)
	exe=$ROOT/zig-out/desktop/counter
fi
unset SDL_VIDEO_DRIVER
case $mode in
wayland) export SHP_VIDEO=wayland SHP_DECOR=app ;;
x11) export SHP_VIDEO=x11 SHP_DECOR=auto ;;
server) export SHP_VIDEO=wayland SHP_DECOR=server ;;
libdecor) export SHP_VIDEO=wayland SHP_DECOR=libdecor ;;
esac
echo "[decor-check] mode $mode: SHP_VIDEO=$SHP_VIDEO SHP_DECOR=$SHP_DECOR $exe"
exec timeout --foreground -k 5 240 python3 -I "$ROOT/tests/desktop/manual/decor_check.py" "$exe"
