#!/bin/sh
# A store that a handler starts just before the exit is in the storage file: the quit handler, at
# the close of the window and at a quit of the system, and a click in the frame before the close.
# Usage: quitstore.sh <quitstore app>. No display (SDL offscreen).
APP=$(realpath "$1")
DIR=$(mktemp -d "${TMPDIR:-/tmp}/quitstore.XXXXXX")
trap 'rm -rf "$DIR"' EXIT
fails=0

# One run: name, the keys that the file must have, the input lines.
run() {
	name=$1 want=$2 input=$3
	printf "$input" > "$DIR/$name.txt"
	XDG_DATA_HOME="$DIR/$name" BOINK_APP_NAME=quitstore SDL_VIDEO_DRIVER=offscreen BOINK_LOG=0 BOINK_CHECK=1 \
		timeout 60 "$APP" --input "$DIR/$name.txt" > "$DIR/$name.out" 2>&1
	code=$?
	got=$(sed -n 's/^  "\([a-z]*\)": "kept",*$/\1/p' "$DIR/$name/quitstore/boink-storage.json" 2>/dev/null | tr '\n' ' ')
	if [ $code -eq 0 ] && [ "$got" = "$want" ]; then
		echo "PASS quitstore $name: kept $got"
	else
		echo "FAIL quitstore $name: exit $code, kept '$got', want '$want'"
		tail -5 "$DIR/$name.out"
		fails=$((fails + 1))
	fi
}

run close "quit " 'close\n'
run system "quit " 'quit\n'
run click "click quit " 'click #save\nclose\n'
exit $fails
