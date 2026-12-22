#!/bin/sh
# zig build dvui-test-window -Ddvui (phase 14): the real window loop (loop.zig,
# DVUI's SDL3 backend) with scripted input files (`<app> --input FILE`, see loop.zig).
#
#   run.sh COUNTER TODOS DASHBOARD WINDOWS WIDGETS TODOS_CSS TODOS_TW [A11Y]   (linked window apps; A11Y with AccessKit)
#
# Under X11 (SDL_VIDEO_DRIVER=x11; XWayland on a Wayland desktop): counter, todos, and
# dashboard against the local HTTP server (tests/dvui/real/routes.json). Each run
# must pass every input line (the law after every turn and handler, `expect dispatched`
# as in the headless scripts, idle CPU under 2 % over its `idle` lines), print the same
# dispatch log as the golden <app>.dispatch, close with exit code 0, and pass the exit
# check (0 live Roc allocations, 0 tasks, 0 tree nodes, 0 misused completions). The
# dashboard run must abort exactly 3 requests on the server (asia's timeout, Reload
# mid-round, the close). Then, when WAYLAND_DISPLAY is set, counter on Wayland (the
# decorations the host picks, decor.zig) and the windows app with the app-drawn title
# bars (BOINK_DECOR=app: hit test, maximize, the bar's close through on_close, the child
# window's bar, light and dark). Screenshots go to
# .tmp/screens/. Every process has a time limit; the server is killed at the end.
set -u
HERE=$(cd "$(dirname "$0")" && pwd)
ROOT=$(cd "$HERE/../../.." && pwd)
DIR=$ROOT/.tmp/window-test.$$
SCREENS=$ROOT/.tmp/screens
mkdir -p "$DIR" "$SCREENS" "$ROOT/.tmp/tmp"
export TMPDIR="$ROOT/.tmp/tmp"
COUNTER=$1 TODOS=$2 DASHBOARD=$3 WINDOWS=$(realpath "$4") WIDGETS=$(realpath "$5") TODOS_CSS=$6 TODOS_TW=$7 A11Y=${8:-}
PIDS=""
# The user's dconf database must not change during the step (the a11y check once turned
# AT-SPI on through the user's session bus, which the bus launcher stores there).
DCONF=${XDG_CONFIG_HOME:-$HOME/.config}/dconf/user
dconf_stamp() { if [ -f "$DCONF" ]; then echo "$(stat -c '%Y.%y' "$DCONF") $(sha256sum < "$DCONF" | cut -c1-64)"; else echo none; fi; }
DCONF_BEFORE=$(dconf_stamp)
cleanup() {
	for p in $PIDS; do kill "$p" 2>/dev/null; done
	wait 2>/dev/null
	rm -rf "$DIR" "$ROOT/.tmp/a11y-dvui.$$"
}
trap cleanup EXIT INT TERM

if [ -z "${DISPLAY:-}" ]; then
	echo "[window] no X display (DISPLAY is not set): this step needs a desktop session"
	exit 1
fi

timeout 300 python3 -I "$ROOT/tests/dvui/net/servers.py" http "$DIR/http.port" --routes "$ROOT/tests/dvui/real/routes.json" &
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
	# Under BOINK_LAYOUT=dvui (the deprecated DVUI layout) an input with coordinates for
	# DVUI's layout, when there is one (<name>-dvui.txt: tag rects include DVUI's gap margin).
	if [ "${BOINK_LAYOUT:-}" = dvui ] && [ -f "${input%.txt}-dvui.txt" ]; then input=${input%.txt}-dvui.txt; fi
	sed -e "s#@BASE@#$BASE#g" -e "s#@SCREENS@#$SCREENS#g" "$input" > "$DIR/$name.txt"
	t0=$(date +%s%N)
	if [ -n "${RUN_IN:-}" ]; then
		# In another directory (the fonts and images are embedded assets), with extra environment.
		if [ "$video" = x11 ]; then venv=SDL_VIDEO_DRIVER=x11; else venv=BOINK_VIDEO=wayland; fi
		(cd "$RUN_IN" && env $venv ${RUN_ENV:-} timeout -k 5 60 "$exe" --input "$DIR/$name.txt" "$@") > "$DIR/$name.out" 2> "$DIR/$name.err"
	elif [ "$video" = x11 ]; then
		SDL_VIDEO_DRIVER=x11 timeout -k 5 60 "$exe" --input "$DIR/$name.txt" "$@" > "$DIR/$name.out" 2> "$DIR/$name.err"
	else
		BOINK_VIDEO=wayland timeout -k 5 60 "$exe" --input "$DIR/$name.txt" "$@" > "$DIR/$name.out" 2> "$DIR/$name.err"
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
# CSS M1: the todos styled by a stylesheet and inline CSS (tests/dvui/apps/todos_css.roc):
# the same steps, the same dispatch log, idle with the cascade on.
window todos-css "$TODOS_CSS" "$HERE/todos.txt" x11
# CSS M2: the Tailwind todos (examples/dvui/tailwind_l3/), screenshots for the comparison
# with the same classes in Chromium (tw-web.mjs, when Playwright is installed), and the dev
# loop: the app follows a copy of tw.css (--live-css); once the dark screenshot is
# written, a rule is appended to the copy, and the window must restyle without a restart.
cp "$ROOT/examples/dvui/tailwind_l3/tw.css" "$DIR/live.css"
rm -f "$SCREENS/todos-tw-dark.png"
(
	i=0
	while [ ! -f "$SCREENS/todos-tw-dark.png" ] && [ $i -lt 400 ]; do sleep 0.1; i=$((i + 1)); done
	sleep 0.5
	printf '\n/* live-edit */\n.bg-primary { background-color: #c2410c }\n' >> "$DIR/live.css"
) &
PIDS="$PIDS $!"
window todos-tw "$TODOS_TW" "$HERE/todos-tw.txt" x11 "--live-css=$DIR/live.css"
if [ -x "$ROOT/tools/playwright/node_modules/.bin/playwright" ]; then
	PLAYWRIGHT_BROWSERS_PATH="$ROOT/tools/ms-playwright" timeout 60 node "$HERE/tw-web.mjs" "$SCREENS" || bad "todos-tw web screenshots (tw-web.mjs)"
else
	echo "[window] todos-tw web: Playwright not installed (scripts/fetch-tools.sh), no Chromium screenshots"
fi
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

# Batch 2B: a child OS window, theme_auto switched live, fonts; then HiDPI (BOINK_SCALE=2).
# The fonts are embedded assets: run from / (no file next to the app or in the cwd).
RUN_IN=/
RUN_ENV=
window windows "$WINDOWS" "$HERE/windows.txt" x11
RUN_ENV=BOINK_SCALE=2
window windows-hidpi "$WINDOWS" "$HERE/windows-hidpi.txt" x11
RUN_ENV=

# Batch 3B: the window driver's pick, slide, drag, hover and drop on the widgets example
# (its Panes and Data tabs). Its image is an embedded asset: also run from /.
window widgets "$WIDGETS" "$HERE/widgets.txt" x11
RUN_IN=

if [ -n "${WAYLAND_DISPLAY:-}" ]; then
	window counter-wayland "$COUNTER" "$HERE/counter-wayland.txt" wayland
	# Wayland decorations drawn by the host (decor.zig), forced so that a compositor with
	# server-side decorations runs them too.
	RUN_IN=/
	RUN_ENV=BOINK_DECOR=app
	window windows-wayland "$WINDOWS" "$HERE/windows-wayland.txt" wayland
	RUN_IN=
	RUN_ENV=
else
	echo "[window] no Wayland display: the Wayland run is skipped"
fi

# Real input on the decorations (realinput.py): its dry run always (a simulated
# compositor, nothing injected); the real run moves YOUR pointer through /dev/uinput, so
# only with BOINK_REAL_INPUT=1 (never by default or in CI). It asks you to move the pointer
# into the test window first.
if timeout 60 python3 -I "$HERE/realinput.py" --dry-run > "$DIR/realinput-dry.out" 2>&1; then
	echo "[window] realinput --dry-run: $(tail -1 "$DIR/realinput-dry.out")"
else
	bad "realinput --dry-run"
	tail -8 "$DIR/realinput-dry.out"
fi
# The guided check's own checks (tests/dvui/manual/decor_check.py) on a recorded log.
if python3 -I "$ROOT/tests/dvui/manual/decor_check.py" --replay "$ROOT/tests/dvui/manual/decor-replay.log" > "$DIR/decor-replay.out" 2>&1; then
	echo "[window] decor_check --replay: $(tail -1 "$DIR/decor-replay.out")"
else
	bad "decor_check --replay"
	cat "$DIR/decor-replay.out"
fi
if [ "${BOINK_REAL_INPUT:-}" = 1 ] && [ -n "${WAYLAND_DISPLAY:-}" ]; then
	if timeout -k 5 120 python3 -I "$HERE/realinput.py" "$COUNTER"; then
		echo "[window] realinput (wayland, your pointer): passed"
	else
		bad "realinput (wayland, your pointer)"
	fi
else
	echo "[window] realinput: skipped (it moves your real pointer: BOINK_REAL_INPUT=1 zig build dvui-test-window -Ddvui)"
fi

# Accessibility (AccessKit): tests/dvui/apps/a11y.roc read back over AT-SPI from /
# (names, roles, value, states, focus; Save and OK pressed through AT-SPI actions), in a
# private D-Bus session with a private HOME (tests/dvui/a11y/private-session.sh).
if [ -n "$A11Y" ]; then
	# In a private session (private-session.sh): AT-SPI is turned on there, never on the
	# user's session bus, and the user's dconf database must be unchanged afterwards.
	timeout -k 5 90 sh "$HERE/../a11y/private-session.sh" "$ROOT/.tmp/a11y-dvui.$$" python3 -I -B "$HERE/../a11y/atspi.py" "$(realpath "$A11Y")" > "$DIR/a11y.out" 2>&1
	code=$?
	grep -v 'dbind-WARNING\|^$' "$DIR/a11y.out" | sed 's/^/  /'
	if [ $code -eq 77 ]; then
		echo "[window] a11y: AT-SPI not available, skipped"
	elif [ $code -ne 0 ]; then
		bad "a11y: AT-SPI check failed (exit $code)"
	fi
else
	echo "[window] a11y: built without AccessKit (-Daccesskit=false), skipped"
fi

DCONF_AFTER=$(dconf_stamp)
if [ "$DCONF_BEFORE" != "$DCONF_AFTER" ]; then bad "the user's dconf database ($DCONF) changed during the step: $DCONF_BEFORE -> $DCONF_AFTER"; fi

if [ $fails -ne 0 ]; then
	echo "[window] $fails failure(s)"
	exit 1
fi
echo "[window] all passed"
exit 0
