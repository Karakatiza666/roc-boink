#!/bin/sh
# zig build desktop-test-window -Ddesktop (phase 14): the real window loop (loop.zig,
# DVUI's SDL3 backend) with scripted input files (`<app> --input FILE`, see loop.zig).
#
#   run.sh COUNTER TODOS DASHBOARD WINDOWS WIDGETS FONTS   (linked window apps; DVUI's src/fonts)
#
# Under X11 (SDL_VIDEO_DRIVER=x11; XWayland on a Wayland desktop): counter, todos, and
# dashboard against the local HTTP server (tests/desktop/real/routes.json). Each run
# must pass every input line (the law after every turn and handler, `expect dispatched`
# as in the headless scripts, idle CPU under 2 % over its `idle` lines), print the same
# dispatch log as the golden <app>.dispatch, close with exit code 0, and pass the exit
# check (0 live Roc allocations, 0 tasks, 0 tree nodes, 0 misused completions). The
# dashboard run must abort exactly 3 requests on the server (asia's timeout, Reload
# mid-round, the close). Then counter once on Wayland when WAYLAND_DISPLAY is set
# (SHP_VIDEO=wayland: no libdecor GTK plugin, see loop.zig). Screenshots go to
# .tmp/screens/. Every process has a time limit; the server is killed at the end.
set -u
HERE=$(cd "$(dirname "$0")" && pwd)
ROOT=$(cd "$HERE/../../.." && pwd)
DIR=$ROOT/.tmp/window-test.$$
SCREENS=$ROOT/.tmp/screens
mkdir -p "$DIR" "$SCREENS" "$ROOT/.tmp/tmp"
export TMPDIR="$ROOT/.tmp/tmp"
COUNTER=$1 TODOS=$2 DASHBOARD=$3 WINDOWS=$(realpath "$4") WIDGETS=$5 FONTS=$6
PIDS=""
cleanup() {
	for p in $PIDS; do kill "$p" 2>/dev/null; done
	wait 2>/dev/null
	rm -rf "$DIR"
}
trap cleanup EXIT INT TERM

if [ -z "${DISPLAY:-}" ]; then
	echo "[window] no X display (DISPLAY is not set): this step needs a desktop session"
	exit 1
fi

timeout 300 python3 -I "$ROOT/tests/desktop/net/servers.py" http "$DIR/http.port" --routes "$ROOT/tests/desktop/real/routes.json" &
PIDS="$PIDS $!"
i=0
while [ ! -f "$DIR/http.port" ]; do
	i=$((i + 1))
	[ $i -gt 100 ] && { echo "[window] the server did not start"; exit 1; }
	sleep 0.1
done
BASE=http://127.0.0.1:$(cat "$DIR/http.port")

fails=0
bad() {
	echo "[window] FAIL: $*"
	fails=$((fails + 1))
}

aborted() {
	python3 -I -c 'import sys, urllib.request; print(urllib.request.urlopen(sys.argv[1] + "/stats", timeout=5).read().decode().split("=")[1])' "$BASE"
}

# One window run: name, exe, input file, video (x11|wayland), app arguments...
window() {
	name=$1 exe=$2 input=$3 video=$4
	shift 4
	sed -e "s#@BASE@#$BASE#g" -e "s#@SCREENS@#$SCREENS#g" "$input" > "$DIR/$name.txt"
	t0=$(date +%s%N)
	if [ -n "${RUN_IN:-}" ]; then
		# Batch 2B: in a directory (relative font paths), with extra environment.
		(cd "$RUN_IN" && env SDL_VIDEO_DRIVER=x11 ${RUN_ENV:-} timeout -k 5 60 "$exe" --input "$DIR/$name.txt" "$@") > "$DIR/$name.out" 2> "$DIR/$name.err"
	elif [ "$video" = x11 ]; then
		SDL_VIDEO_DRIVER=x11 timeout -k 5 60 "$exe" --input "$DIR/$name.txt" "$@" > "$DIR/$name.out" 2> "$DIR/$name.err"
	else
		SHP_VIDEO=wayland timeout -k 5 60 "$exe" --input "$DIR/$name.txt" "$@" > "$DIR/$name.out" 2> "$DIR/$name.err"
	fi
	code=$?
	ms=$(( ($(date +%s%N) - t0) / 1000000 ))
	sed -e "s#$BASE#@BASE@#g" "$DIR/$name.out" > "$DIR/$name.norm"
	# The dispatch log: the lines between "dispatch log (N records):" and the result line.
	sed -n '/^dispatch log (/,/^\(passed\|FAILED\):/p' "$DIR/$name.norm" | sed '1d;$d' > "$DIR/$name.dispatch"
	if [ $code -ne 0 ]; then
		bad "$name ($video): exit code $code"
		grep -v '^ok ' "$DIR/$name.norm" | tail -15
		grep -v '^info(' "$DIR/$name.err" | tail -10
		return
	fi
	if [ -f "$HERE/$name.dispatch" ] && ! cmp -s "$DIR/$name.dispatch" "$HERE/$name.dispatch"; then
		bad "$name ($video): the dispatch log differs from $name.dispatch"
		diff "$HERE/$name.dispatch" "$DIR/$name.dispatch" | head -20
		return
	fi
	if grep -q 'abandoned tasks leak' "$DIR/$name.err"; then
		bad "$name ($video): a task was abandoned"
		grep -E 'abandoned|exit check' "$DIR/$name.err" | head -5
		return
	fi
	echo "[window] $name ($video): $(grep -E '^(passed|FAILED):' "$DIR/$name.norm") ($ms ms)"
	grep '^idle ' "$DIR/$name.norm" | sed 's/^/[window]   /'
	grep '^screenshot ' "$DIR/$name.norm" | sed "s#$ROOT/##; s/^/[window]   /"
	grep -E '^\[host\] (window|exit check)' "$DIR/$name.err" | sed 's/^/[window]   /'
}

window counter "$COUNTER" "$HERE/counter.txt" x11
window todos "$TODOS" "$HERE/todos.txt" x11
a0=$(aborted)
window dashboard "$DASHBOARD" "$HERE/dashboard.txt" x11 "$BASE/d"
i=0
while [ $(($(aborted) - a0)) -lt 3 ] && [ $i -lt 30 ]; do
	sleep 0.1
	i=$((i + 1))
done
sleep 0.2
got=$(($(aborted) - a0))
if [ "$got" -ne 3 ]; then bad "dashboard: the server saw $got aborted request(s), expected 3"; else echo "[window] dashboard: the server saw $got aborted request(s)"; fi

# Batch 2B: a child OS window, theme_auto switched live, fonts; then HiDPI (SHP_SCALE=2).
RUN_IN=$FONTS
RUN_ENV=
window windows "$WINDOWS" "$HERE/windows.txt" x11
RUN_ENV=SHP_SCALE=2
window windows-hidpi "$WINDOWS" "$HERE/windows-hidpi.txt" x11
RUN_IN=
RUN_ENV=

# Batch 3B: the window driver's pick, slide, drag, hover and drop on the widgets example
# (its Panes and Data tabs; run from the repository root for the image path).
window widgets "$WIDGETS" "$HERE/widgets.txt" x11

if [ -n "${WAYLAND_DISPLAY:-}" ]; then
	window counter-wayland "$COUNTER" "$HERE/counter-wayland.txt" wayland
else
	echo "[window] no Wayland display: the Wayland run is skipped"
fi

if [ $fails -ne 0 ]; then
	echo "[window] $fails failure(s)"
	exit 1
fi
echo "[window] all passed"
exit 0
