#!/bin/sh
# An `every` tick of a run with no check writes the model and renders no whole view (the render
# law is for tests and BOINK_CHECK). Usage: every-law.sh <every_law app>. No display (SDL offscreen).
log=$(SDL_VIDEO_DRIVER=offscreen BOINK_LOG=0 BOINK_CHECK= timeout 3 "$1" 2>&1)
ticks=$(printf '%s\n' "$log" | grep -c '"tick"')
labels=$(printf '%s\n' "$log" | grep -c '"label"')
if [ "$ticks" -gt 10 ] && [ "$labels" -le $((ticks + 2)) ]; then
	echo "PASS every-law: $ticks ticks, $labels label calls"
else
	echo "FAIL every-law: $ticks ticks, $labels label calls (want > 10 ticks and at most one call each, and the mount's)"
	exit 1
fi
