#!/bin/sh
# dvui-gpu-window: the DVUI GPU host (window-gpu) with no display of the machine.
# Usage: run.sh LIBWGPU COUNTER WINDOWS CANVAS PLAIN_CANVAS LOOP ODD_IMAGES HUD. The Vulkan ICD: VK_ICD_FILENAMES.
#
# | Run | Video | Checks |
# | --- | --- | --- |
# | counter, windows | offscreen | screenshots of P's target against the goldens, the window shows with its first frame |
# | counter, frame loop | offscreen | `Dvui.latency` reaches `Present.Options.latency` (1 with no prop, 2 for `Smooth`) |
# | canvas | offscreen, P 40 ms per record | a GPU canvas in DVUI's pass (goldens), no read-back, `frame!` answers after its present, no wait for a record slot, the canvas goes and comes back |
# | controls over a canvas | offscreen | the picture shows through a panel (golden), a press beside the controls is one of the game |
# | frame loop, P 40 ms per record | P's record slots pace the turns, arrival turns come, a hidden window stops the loop (golden) |
# | frame loop | with no vsync the turns run above 60 a second |
# | frame loop, one record held back | P reports `throttled`: the loop stops, retries and goes on |
# | frame loop | x11: the turns advance on a real swapchain |
# | canvas; frame loop, twice | offscreen | the pipelines are in a file of the app (hostlib/gpu/pipe_file.zig), also after a run that read one |
# | canvas on the plain `window` host | offscreen | GPU kinds answer status 3 with the cause |
# | odd pictures | offscreen | a picture over the limit of the device, or with an odd header, leaves the rest of the window (tests/dvui/window/odd-images.sh) |
# | 5 failed starts | offscreen, dummy | the exact stderr line, exit code 1, no window |
# | counter | x11 (an Xvfb of tests/gpu/x11.sh) | a real swapchain, its screenshot against the golden |
#
# UPDATE=1 writes the goldens from this run.
abs() { case $1 in /*) echo "$1" ;; *) echo "$PWD/$1" ;; esac; }
WGPU=$(abs "$1") COUNTER=$(abs "$2") WINDOWS=$(abs "$3") CANVAS=$(abs "$4") PLAIN=$(abs "$5") LOOP=$(abs "$6") ODD=$(abs "$7") HUD=$(abs "$8")
HERE=$(cd "$(dirname "$0")" && pwd)
ROOT=$(cd "$HERE/../../.." && pwd)
DIR=$ROOT/.tmp/dvui-gpu
SCREENS=$DIR/screens
rm -rf "$DIR"
mkdir -p "$SCREENS"
fails=0
bad() {
	echo "[gpu] FAILED: $*"
	fails=$((fails + 1))
}
export BOINK_LOG=0 XDG_CACHE_HOME="$DIR/cache"

# One app run with --input: name, exe, input, video, environment...
app() {
	name=$1 exe=$2 input=$3 video=$4
	shift 4
	sed -e "s#@SCREENS@#$SCREENS#g" "$input" > "$DIR/$name.txt"
	(cd / && env SDL_VIDEO_DRIVER="$video" BOINK_GPU_FALLBACK=1 BOINK_WGPU_LIB="$WGPU" "$@" timeout -k 5 120 "$exe" --input "$DIR/$name.txt") > "$DIR/$name.out" 2> "$DIR/$name.err"
	code=$?
	if [ $code -ne 0 ] || ! grep -q '^passed:' "$DIR/$name.out"; then
		bad "$name: exit $code"
		tail -n 20 "$DIR/$name.out" "$DIR/$name.err"
		return
	fi
	# The window was hidden until P had its first frame.
	if ! grep -q '^\[host\] gpu: window 1 shown with frame 1 (hidden before: yes)$' "$DIR/$name.err"; then
		bad "$name: the window did not show with its first frame"
		grep '^\[host\]' "$DIR/$name.err"
	fi
	echo "[gpu] $name: passed ($video)"
}

shot() {
	env UPDATE="${UPDATE:-}" python3 -I "$HERE/pngdiff.py" "$SCREENS/$1" "$HERE/${2:-$1}" || bad "screenshot $1"
}

# A side of 9000 pixels is over the limit of SwiftShader, 8192, and under the general one.
BOINK_GPU_FALLBACK=1 BOINK_WGPU_LIB="$WGPU" sh "$HERE/../window/odd-images.sh" "$ODD" wide-9000 || bad "odd pictures"

app counter "$COUNTER" "$HERE/counter.txt" offscreen
shot counter.png
shot counter-2.png
# `Dvui.latency` reaches P's options: 1 with no prop, 2 for `Smooth` (the loop app).
latency() { # name, want
	grep -q "^\[host\] gpu: present latency $2\$" "$DIR/$1.err" || bad "$1: present latency is not $2"
}
latency counter 1
app windows "$WINDOWS" "$HERE/windows.txt" offscreen
shot windows.png

# The canvas: a slow present, so that a `frame!` answered early and a frame without a free slot show.
app canvas "$CANVAS" "$HERE/canvas.txt" offscreen BOINK_GPU_TEST_SLOW_PRESENT=40
shot canvas.png
shot canvas-2.png
shot canvas-3.png
# Each `frame!` answers after P is done with the record that was handed after it.
awk '/^\[host\] gpu: frame! /{ n++; r = $8 + 0; p = $10 + 0; if (p < r) bad++ } END { exit !(n >= 2 && !bad) }' "$DIR/canvas.err" || {
	bad "canvas: frame! did not answer after its present"
	grep '^\[host\] gpu: frame!' "$DIR/canvas.err"
}
grep -q '^\[host\] gpu: display readbacks 0, slot waits 0$' "$DIR/canvas.err" || {
	bad "canvas: a read-back for display, or a frame that waited for a slot"
	grep '^\[host\] gpu: display' "$DIR/canvas.err"
}
kept() { # name, the file name of the program
	folder=$XDG_CACHE_HOME/$(basename "$2")
	[ -s "$folder/gpu-pipelines" ] && [ ! -e "$folder/gpu-pipelines.used" ] || bad "$1: no file of the pipelines in $folder"
}
kept canvas "$CANVAS"
app hud "$HUD" "$HERE/hud.txt" offscreen
shot hud.png
# The frame loop. `turns NAME A B`: the vsync turns between the A-th and B-th `window turns`.
# `records NAME A B`: the records handed to P between the same two.
delta() { # field name a b
	awk -v f="$1" -v a="$3" -v b="$4" '/^\[host\] gpu: turns /{ n++; if (n == a) x = $f; if (n == b) y = $f } END { print y - x }' "$DIR/$2.err"
}
turns() { delta 4 "$@"; }
records() { delta 7 "$@"; }
between() { # what, value, low, high
	if [ "$2" -lt "$3" ] || [ "$2" -gt "$4" ]; then
		bad "$1: $2 vsync turns (expected $3 to $4)"
	else
		echo "[gpu]   $1: $2 vsync turns"
	fi
}
sed -e 's/@ARRIVAL@/yes/' "$HERE/loop.txt" > "$DIR/loop-slow.in"
# 40 ms per record: a turn for each record that P takes (a 60 Hz timer gives more turns than
# records). Counted against the records, so a slow runner gives fewer of both.
app loop "$LOOP" "$DIR/loop-slow.in" offscreen BOINK_GPU_TEST_SLOW_PRESENT=40
slow=$(turns loop 1 2)
between "loop: 1 s at 40 ms per record" "$slow" 3 $(($(records loop 1 2) + 2))
between "loop: hidden" "$(turns loop 3 4)" 0 1
between "loop: shown again" "$(turns loop 4 5)" 2 $(($(records loop 4 5) + 2))
shot loop.png
latency loop 2
# With no slow present and no vsync (offscreen): above the 60 a second of a timer or of max_fps.
grep -v '#shown' "$HERE/loop.txt" | grep -v '#show$' > "$DIR/loop-fast.in"
kept loop "$LOOP"
app loop-fast "$LOOP" "$DIR/loop-fast.in" offscreen
kept loop-fast "$LOOP"
between "loop: 1 s, no slow present" "$(turns loop-fast 1 2)" 80 1000000
between "loop: hidden, no slow present" "$(turns loop-fast 3 4)" 0 1
# P holds the 40th record back: the loop stops, retries after 250 ms and goes on.
app loop-throttled "$LOOP" "$DIR/loop-fast.in" offscreen BOINK_CHECK=1 BOINK_GPU_TEST_THROTTLE=40
awk '/^\[host\] gpu: frame loop: throttled, stopped$/{ t++ } /^\[host\] gpu: frame loop: retry after throttled$/{ if (t) r++ } END { exit !(t == 1 && r == 1) }' "$DIR/loop-throttled.err" || {
	bad "loop-throttled: no stop and retry"
	grep '^\[host\] gpu: frame loop' "$DIR/loop-throttled.err"
}
between "loop: after the retry" "$(turns loop-throttled 1 2)" 80 1000000

# The plain window host: no GPU, its own text.
(cd / && env SDL_VIDEO_DRIVER=offscreen BOINK_CHECK=1 timeout -k 5 120 "$PLAIN" --input "$HERE/plain.txt") > "$DIR/plain.out" 2> "$DIR/plain.err"
code=$?
if [ $code -ne 0 ] || ! grep -q '^passed:' "$DIR/plain.out"; then
	bad "plain: exit $code"
	tail -n 20 "$DIR/plain.out" "$DIR/plain.err"
else
	echo "[gpu] plain: passed"
fi

# A failed start: name, the expected stderr line (a prefix with ...), video, environment...
fail() {
	name=$1 want=$2 video=$3
	shift 3
	(cd / && env SDL_VIDEO_DRIVER="$video" "$@" timeout -k 5 60 "$COUNTER" --input "$HERE/fail.txt") > "$DIR/$name.out" 2> "$DIR/$name.err"
	code=$?
	got=$(grep -v '^\[host\] gpu: wgpu' "$DIR/$name.err")
	case $want in
	*...) ok=0; case $got in "${want%...}"*) ok=1 ;; esac ;;
	*) ok=0; [ "$got" = "$want" ] && ok=1 ;;
	esac
	if [ $code -ne 1 ] || [ $ok -ne 1 ] || [ "$(printf '%s\n' "$got" | wc -l)" -ne 1 ] || [ -s "$DIR/$name.out" ]; then
		bad "$name: exit $code, stderr:"
		cat "$DIR/$name.err" "$DIR/$name.out"
		echo "[gpu]   expected: $want"
		return
	fi
	echo "[gpu] $name: $got"
}

P='[host] this app draws with the GPU'
N=' and needs Vulkan (Linux), Direct3D 12 (Windows) or Metal (macOS)'
fail no-library "$P: wgpu-native is missing (/nonexistent/libwgpu_native.so: /nonexistent/libwgpu_native.so: cannot open shared object file: No such file or directory)" offscreen BOINK_CHECK=1 BOINK_WGPU_LIB=/nonexistent/libwgpu_native.so
# Not a check run: BOINK_NO_DIALOG=1 alone keeps the dialog away.
fail no-library-nodialog "$P: wgpu-native is missing (/nonexistent/libwgpu_native.so: /nonexistent/libwgpu_native.so: cannot open shared object file: No such file or directory)" offscreen BOINK_NO_DIALOG=1 BOINK_WGPU_LIB=/nonexistent/libwgpu_native.so
fail no-adapter "$P$N: no adapter (Vulkan; ..." offscreen BOINK_CHECK=1 BOINK_GPU_FALLBACK=1 BOINK_WGPU_LIB="$WGPU" VK_ICD_FILENAMES=/nonexistent/icd.json VK_DRIVER_FILES=/nonexistent/icd.json
# A software adapter only with BOINK_GPU_FALLBACK=1 (CI). The ICD must be a software one here.
case ${VK_ICD_FILENAMES:-} in
*swiftshader* | *lvp_icd*) ;;
*) bad "software-adapter: VK_ICD_FILENAMES is not SwiftShader or lavapipe" ;;
esac
fail software-adapter "$P$N: no adapter (Vulkan; only a software adapter, ..." offscreen BOINK_CHECK=1 BOINK_WGPU_LIB="$WGPU"
fail no-device "$P$N: no device (..." offscreen BOINK_CHECK=1 BOINK_GPU_FALLBACK=1 BOINK_GPU_TEST_FAIL=device BOINK_WGPU_LIB="$WGPU"
fail no-surface "$P: no surface on the window (dummy: no native window)" dummy BOINK_CHECK=1 BOINK_GPU_FALLBACK=1 BOINK_WGPU_LIB="$WGPU"

# A real swapchain: X11 on an Xvfb (Fifo), its screenshot a read of the window.
if command -v Xvfb > /dev/null; then
	sed -e "s#@SCREENS@#$SCREENS#g" -e "s#counter#x11-counter#g" "$HERE/counter.txt" > "$DIR/x11.txt"
	(cd / && env BOINK_GPU_FALLBACK=1 BOINK_WGPU_LIB="$WGPU" BOINK_CHECK=1 SDL_VIDEO_DRIVER=x11 bash "$ROOT/tests/gpu/x11.sh" "$COUNTER" --input "$DIR/x11.txt") > "$DIR/x11.out" 2> "$DIR/x11.err"
	code=$?
	if [ $code -ne 0 ] || ! grep -q '^passed:' "$DIR/x11.out"; then
		bad "x11: exit $code"
		tail -n 20 "$DIR/x11.out" "$DIR/x11.err"
	elif ! grep -q 'shown with frame 1 (hidden before: yes)$' "$DIR/x11.err"; then
		bad "x11: the window did not show with its first frame"
	else
		echo "[gpu] x11: passed"
		UPDATE= shot x11-counter.png counter.png
	fi
	# The frame loop on the swapchain: reads and mail come back, the turns advance, hidden stops.
	sed -e "s#@SCREENS@#$SCREENS#g" -e "s#loop.png#x11-loop.png#" -e '/#shown/d' -e '/#show$/d' "$HERE/loop.txt" > "$DIR/x11-loop.txt"
	(cd / && env BOINK_GPU_FALLBACK=1 BOINK_WGPU_LIB="$WGPU" BOINK_CHECK=1 SDL_VIDEO_DRIVER=x11 bash "$ROOT/tests/gpu/x11.sh" "$LOOP" --input "$DIR/x11-loop.txt") > "$DIR/x11-loop.out" 2> "$DIR/x11-loop.err"
	code=$?
	if [ $code -ne 0 ] || ! grep -q '^passed:' "$DIR/x11-loop.out"; then
		bad "x11-loop: exit $code"
		tail -n 20 "$DIR/x11-loop.out" "$DIR/x11-loop.err"
	else
		echo "[gpu] x11-loop: passed"
		between "x11 loop: 1 s" "$(turns x11-loop 1 2)" 10 1000000
		between "x11 loop: hidden" "$(turns x11-loop 3 4)" 0 1
	fi
else
	bad "x11: Xvfb is not installed"
fi

if [ $fails -ne 0 ]; then
	echo "[gpu] dvui-gpu-window: $fails failure(s)"
	exit 1
fi
echo "[gpu] dvui-gpu-window: passed"
