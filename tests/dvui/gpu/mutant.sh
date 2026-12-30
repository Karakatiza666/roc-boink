#!/usr/bin/env bash
# dvui-gpu-window-mutants: each mutant of the GPU host's DVUI backend must fail dvui-gpu-window.
# mutant.sh ZIG ROC [NAME...]: for each mutant (or each NAME), a copy of platforms/dvui/host with
# the edit, then `zig build dvui-gpu-window -Ddvui-gpu-host=<copy>` (the checkout is not edited).
# mutant.sh --list: the names (scripts/ci.sh runs each in a job of its own, about 3 min each).
#
# | Mutant | Edit | Caught by |
# | --- | --- | --- |
# | shown-early | the window is made without SDL_WINDOW_HIDDEN | the show line: hidden before: no |
# | software-always | software adapters without BOINK_GPU_FALLBACK=1 | the software-adapter start |
# | surface-silent | no line when the window has no surface | the no-surface start |
# | display-readback | the GPU host reads the surface back after `frame!` | display readbacks 1 |
# | frame-early | `frame!` answers before P is done with its record | the answered line: presented < record |
# | no-slot-pacing | the loop draws with no free record slot | slot waits above 0 |
# | canvas-not-drawn | the canvas draws no texture | the canvas goldens |
# | timer-source | the frame loop keeps the 60 Hz timer | more turns than records at 40 ms per record |
# | empty-turn-no-frame | a turn with an empty list draws no frame | the turns (the loop stalls) |
# | hidden-runs | a hidden window does not stop the loop | the turns of the hidden window |
# | throttled-dropped | P's `throttled` does not reach the loop | no stop and retry line |
# | arrival-waits | no arrival turn while the loop runs | arrival no |
# | surface-name-freed | the name of a canvas that goes is freed before its last use | the old picture in the canvas that came back, or a crash |
# | events-to-main | the events of a child window go to the main window | the SDL click in the child window |
set -u
muts="shown-early software-always surface-silent display-readback frame-early no-slot-pacing canvas-not-drawn"
muts="$muts timer-source empty-turn-no-frame hidden-runs throttled-dropped arrival-waits events-to-main surface-name-freed"
if [ "${1:-}" = --list ]; then
	printf '%s\n' $muts
	exit 0
fi
cd "$(dirname "$0")/../../.."
root=$PWD
zig=$1 roc=$2
shift 2
for name in "$@"; do
	case " $muts " in *" $name "*) ;; *) echo "mutant.sh: not a mutant: $name"; exit 2 ;; esac
done
[ $# -eq 0 ] || muts="$*"
B=platforms/dvui/host/gpu_backend.zig
T=platforms/dvui/host/tasks.zig
L=platforms/dvui/host/loop.zig
W=platforms/dvui/host/widgets.zig
edit() { # file old new: in the copy of the host
	python3 -I - "$d/host/$(basename "$1")" "$2" "$3" <<-'PY' || exit 3
		import sys
		p, old, new = sys.argv[1:]
		s = open(p).read()
		if s.count(old) != 1:
		    sys.exit("mutant: %s: %d matches of %r" % (p, s.count(old), old))
		open(p, "w").write(s.replace(old, new))
	PY
}
killed=0 n=0
for name in $muts; do
	d=$root/.tmp/dvui-gpu-mutant/$name
	rm -rf "$d"
	mkdir -p "$d"
	cp -r platforms/dvui/host "$d/host"
	case $name in
shown-early) edit "$B" "c.SDL_WINDOW_RESIZABLE | c.SDL_WINDOW_HIDDEN |" "c.SDL_WINDOW_RESIZABLE |" ;;
software-always) edit "$B" ".software = start.softwareAllowed(" ".software = true or start.softwareAllowed(" ;;
surface-silent) edit "$B" "        _ = fail(.{ .surface = .{ .driver = videoDriver(), .why = whyText(e) } }, true);" "" ;;
display-readback) edit "$T" "const gpu_screen = !gpu_inproc and !gpu_none;" "const gpu_screen = !gpu_none;" ;;
frame-early) edit "$T" "for (gpu_waits.items) |*w| if (w.held) if (w.barrier) |b| if (done >= b) {" "for (gpu_waits.items) |*w| if (w.held) if (w.barrier) |b| if (done + 100 >= b) {" ;;
no-slot-pacing) edit "$L" "if (comptime gpu_host) if (framed and !slot_free) {" "if (comptime false) if (framed and !slot_free) {" ;;
canvas-not-drawn) edit "$W" "dvui.renderTexture(dvui.backend.canvasTexture(handle, pw, ph), rs, .{}) catch {};" "_ = handle;" ;;
timer-source) edit "$T" "game.vsync.slot = free;" "_ = free;" ;;
empty-turn-no-frame) edit "$T" "!arrival and game.vsync.slot != null" "false and game.vsync.slot != null" ;;
hidden-runs) edit "$L" "c.SDL_WINDOW_OCCLUDED | c.SDL_WINDOW_MINIMIZED | c.SDL_WINDOW_HIDDEN;" "c.SDL_WINDOW_OCCLUDED | c.SDL_WINDOW_MINIMIZED;" ;;
throttled-dropped) edit "$L" "if (Sdl.takeThrottled()) tasks.gameThrottled();" "_ = Sdl.takeThrottled();" ;;
arrival-waits) edit "$T" "if (mode == .real and gameRunning() and game.vsync.due(now)) return;" "if (mode == .real and gameRunning()) return;" ;;
events-to-main) edit "$B" "if (self.window == target) {" "if (self.window == target or true) {" ;;
surface-name-freed) edit "$T" "            known = k.name;" "            gpa.free(k.name); known = null;" ;;
	esac
	n=$((n + 1))
	timeout 900 "$zig" build -Droc="$roc" -Ddvui -Dgpu -Ddvui-gpu-host="$d/host" dvui-gpu-window --summary none > "$d/out.txt" 2>&1
	code=$?
	if [ $code -ne 0 ] && grep -q '^\[gpu\] FAILED' "$d/out.txt"; then
		echo "MUTANT $name: killed ($(grep -m1 '^\[gpu\] FAILED' "$d/out.txt" | sed 's/^\[gpu\] FAILED: //'))"
		killed=$((killed + 1))
	elif [ $code -eq 0 ]; then
		echo "MUTANT $name: SURVIVED"
	else
		echo "MUTANT $name: BROKEN (exit $code)"
		grep -m5 'error' "$d/out.txt"
	fi
done
rm -rf "$root/.tmp/dvui-gpu-mutant"
echo "dvui-gpu-window mutants: $killed of $n killed"
[ $killed -eq $n ]
