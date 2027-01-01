#!/bin/sh
# When the render law runs: it renders the whole view, so an `every` tick calls the label once more.
# Usage: every-law.sh <every_law app>. No display (SDL offscreen).
#
# | Run | Law |
# | --- | --- |
# | no script | no |
# | a script | yes |
# | a script with BOINK_CHECK=0, to measure time | no, and the result line says so |
script=$(mktemp) && trap 'rm -f "$script"' EXIT
echo "wait 2000" > "$script"
failed=0
check() { # NAME LAW(yes|no) RESULT_LINE BOINK_CHECK [args]
	name=$1 law=$2 line=$3 env=$4
	shift 4
	log=$(SDL_VIDEO_DRIVER=offscreen BOINK_LOG=0 BOINK_CHECK=$env timeout 3 "$@" 2>&1)
	ticks=$(printf '%s\n' "$log" | grep -c '"tick"')
	labels=$(printf '%s\n' "$log" | grep -c '"label"')
	# One call each, and the mount's.
	if [ "$labels" -le $((ticks + 2)) ]; then got=no; else got=yes; fi
	if [ "$ticks" -gt 10 ] && [ $got = "$law" ] && printf '%s\n' "$log" | grep -qF -- "$line"; then
		echo "PASS every-law, $name: $ticks ticks, $labels label calls"
	else
		echo "FAIL every-law, $name: $ticks ticks, $labels label calls (want > 10 ticks, law: $law, and the line \"$line\")"
		failed=1
	fi
}
check "no script" no "" "" "$1"
check "script" yes "law after every turn and handler" "" "$1" --input "$script"
check "script with BOINK_CHECK=0" no "no law (BOINK_CHECK=0)" 0 "$1" --input "$script"
exit $failed
