#!/bin/sh
# An app that ends before the first step of its `--input` script fails (tests/dvui/apps/no_window.roc).
# A script with no step passes. No display (SDL offscreen). Usage: no-window.sh <no_window app>
APP=$(realpath "$1")
DIR=$(mktemp -d "${TMPDIR:-/tmp}/no-window.XXXXXX")
trap 'rm -rf "$DIR"' EXIT
run() { SDL_VIDEO_DRIVER=offscreen BOINK_LOG=0 timeout 20 "$APP" --input "$DIR/steps" > "$DIR/log" 2>&1; }
bad() {
	tail -5 "$DIR/log"
	echo "FAIL no-window $1"
	exit 1
}

echo 'expect text #none "nothing"' > "$DIR/steps"
run
code=$?
[ $code = 1 ] && grep -q '^FAIL: the app ended before the first step' "$DIR/log" || bad "a script with a step: exit $code, want 1 and a message"
echo > "$DIR/steps"
run || bad "an empty script: exit $?, want 0"
echo "PASS no-window"
