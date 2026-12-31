#!/bin/sh
# Pictures with the headers that no picture tool writes (tests/dvui/apps/odd_images.roc): the app
# goes on, and the rest of the window is drawn. No display (SDL offscreen).
# Usage: odd-images.sh <odd_images app> [PICTURE...]   PICTURE: also not drawn on this host.
#
# | Pictures | Check |
# | --- | --- |
# | top-down | the same screenshot as bottom-up, the picture with its rows in the other order |
# | a side of 0 or below, more than the limit, a cut BMP, no picture | the same screenshot as with no bytes, one line on standard error |
# | huge-png, which has a header and no pixels | the app goes on |
APP=$(realpath "$1")
shift
DIR=$(mktemp -d "${TMPDIR:-/tmp}/odd-images.XXXXXX")
trap 'rm -rf "$DIR"' EXIT
fails=0
fail() {
	echo "FAIL odd-images $1"
	fails=$((fails + 1))
}

# show NAME: one run of the app with this picture, its screenshot in NAME.png. A decoder that
# believes a header of 480 million pixels takes longer than the time limit.
show() {
	printf 'expect text #after "after"\nwait 100\nscreenshot "%s/%s.png"\nclose\n' "$DIR" "$1" > "$DIR/$1.txt"
	SDL_VIDEO_DRIVER=offscreen BOINK_LOG=0 BOINK_CHECK=1 timeout 20 "$APP" --input "$DIR/$1.txt" "$1" > "$DIR/$1.log" 2>&1 && return
	fail "$1: exit $?"
	tail -5 "$DIR/$1.log"
}

show none
show bottom-up
cmp -s "$DIR/none.png" "$DIR/bottom-up.png" && fail "bottom-up: the picture does not show"
show top-down
cmp -s "$DIR/bottom-up.png" "$DIR/top-down.png" || fail "top-down: not as bottom-up"
show huge-png
for name in top-down-cut height-0 width-0 height-min width-min wide tall tall-top-down huge-bmp past-png text "$@"; do
	show $name
	cmp -s "$DIR/none.png" "$DIR/$name.png" || fail "$name: the rest of the window differs"
	lines=$(grep -c '^\[host\] the picture "odd" is not drawn: ' "$DIR/$name.log")
	[ "$lines" = 1 ] || fail "$name: $lines lines on standard error, want 1"
done
[ $fails = 0 ] && echo "PASS odd-images: $((15 + $#)) pictures"
exit $fails
