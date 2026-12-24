#!/usr/bin/env bash
# dvui-gpu-window-mutants: each mutant of the GPU host's DVUI backend must fail dvui-gpu-window.
# mutant.sh ZIG ROC: for each mutant, a copy of platforms/dvui/host with the edit, then
# `zig build dvui-gpu-window -Ddvui-gpu-host=<copy>` (the checkout is not edited).
#
# | Mutant | Edit | Caught by |
# | --- | --- | --- |
# | shown-early | the window is made without SDL_WINDOW_HIDDEN | the show line: hidden before: no |
# | software-always | software adapters without BOINK_GPU_FALLBACK=1 | the software-adapter start |
# | surface-silent | no line when the window has no surface | the no-surface start |
set -u
cd "$(dirname "$0")/../../.."
root=$PWD
zig=$1 roc=$2
B=platforms/dvui/host/gpu_backend.zig
muts="shown-early software-always surface-silent"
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
