#!/bin/sh
# The pictures of a code editor (editor.txt) equal the goldens editor*.png. No display (SDL
# offscreen). Usage: editor.sh <editor_look app>. UPDATE=1 writes the goldens from this run.
HERE=$(cd "$(dirname "$0")" && pwd)
ROOT=$(cd "$HERE/../../.." && pwd)
DIR=$ROOT/.tmp/editor-look
rm -rf "$DIR"
mkdir -p "$DIR"
sed "s#@SCREENS@#$DIR#g" "$HERE/editor.txt" > "$DIR/editor.txt"
SDL_VIDEO_DRIVER=offscreen BOINK_LOG=0 BOINK_CHECK=1 timeout 60 "$1" --input "$DIR/editor.txt" || { echo "[editor] FAIL: the run"; exit 1; }
bad=0
for p in editor editor-selected editor-dark; do
	python3 -I "$ROOT/tests/dvui/gpu/pngdiff.py" "$DIR/$p.png" "$HERE/$p.png" || bad=1
done
[ $bad = 0 ] || { echo "[editor] FAIL: a picture differs from its golden, see $DIR"; exit 1; }
