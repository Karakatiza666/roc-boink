#!/bin/sh
# The manual IME check of the Blitz platform (milestone M2, docs/gpu/blitz-design.md 5.4):
# a real input method (fcitx5 or ibus) typing into a Blitz text input. About a minute.
#
#   tests/blitz/manual/ime.sh [wayland|x11] [--exe PATH]
#
# Builds examples/blitz/todos_l3/todos.roc (unless --exe is given) and opens it. You type a word
# with your input method into the field: let the preedit (the underlined composition) show,
# move through the candidates, commit one, press Enter, then close the window. Nothing is
# injected: the script only reads what the host logs (BOINK_LOG_IME=1: the IME requests
# Blitz makes and winit's IME events; BOINK_LOG_EVENTS=1: the events the app got) and
# checks, PASS or FAIL per step, exit code 1 on any failure:
#
#   1. Blitz asked to enable IME when the field got the focus;
#   2. Blitz placed the candidate window (a cursor area);
#   3. the window received IME events (Enabled, Preedit);
#   4. a commit with non-ASCII text arrived;
#   5. the app got an `input` with that text and a `submit` (the todo was added).
#
# Also look: the preedit is underlined in the field, the candidate window sits at the
# caret, and the committed todo shows its glyphs (a system CJK font).
#
#   wayland  (default) the Wayland session (text-input-v3 for fcitx5, ibus)
#   x11      X11 through XWayland (XIM)
. "$(dirname "$0")/../../../scripts/roc-env.sh"
set -eu
ROOT=$(cd "$(dirname "$0")/../../.." && pwd)
mode=wayland
exe=
while [ $# -gt 0 ]; do
	case $1 in
	wayland | x11) mode=$1 ;;
	--exe) exe=$2; shift ;;
	*) sed -n '2,25p' "$0"; exit 2 ;;
	esac
	shift
done
mkdir -p "$ROOT/.tmp/tmp" "$ROOT/.tmp/blitz"
export TMPDIR="$ROOT/.tmp/tmp"
if [ -z "$exe" ]; then
	echo "[ime-check] building examples/blitz/todos_l3/todos.roc..."
	(cd "$ROOT" && systemd-run --user --scope --quiet -p MemoryMax=16G -p MemorySwapMax=0 timeout 600 \
		scripts/blitz.sh host > /dev/null 2>&1)
	(cd "$ROOT" && systemd-run --user --scope --quiet -p MemoryMax=16G -p MemorySwapMax=0 timeout 600 \
		tools/roc/roc build $ROC_LOWER --output=.tmp/blitz/ime-check examples/blitz/todos_l3/todos.roc > /dev/null)
	exe=$ROOT/.tmp/blitz/ime-check
fi
case $mode in
wayland) [ -n "${WAYLAND_DISPLAY:-}" ] || { echo "[ime-check] no Wayland session (WAYLAND_DISPLAY is not set)"; exit 2; } ;;
x11) unset WAYLAND_DISPLAY ;;
esac
log=$ROOT/.tmp/blitz/ime-check.log
echo "[ime-check] input methods running: $(pgrep -l 'fcitx5|ibus-daemon' | awk '{print $2}' | tr '\n' ' ')"
echo "[ime-check] click the field, switch to your input method, type a word (for example"
echo "            'nihon' with Mozc or 'zhongwen' with pinyin), watch the underlined preedit,"
echo "            pick a candidate, then press Enter and close the window (10 minutes at most)."
BOINK_LOG_IME=1 BOINK_LOG_EVENTS=1 timeout 600 "$exe" --boink-check > "$log" 2>&1 || true
fails=0
check() { # description, grep -E pattern
	if grep -Eq "$2" "$log"; then echo "PASS $1"; else echo "FAIL $1"; fails=$((fails + 1)); fi
}
check "Blitz asked to enable IME" '^\[ime\] request enabled=true'
check "Blitz placed the candidate window" '^\[ime\] request cursor_area [0-9-]+,[0-9-]+ [1-9]'
check "the window got Ime(Enabled)" '^\[ime\] event Enabled'
check "the window got a preedit" '^\[ime\] event Preedit\("[^"]'
check "a commit with non-ASCII text" '^\[ime\] event Commit\(".*[^ -~"].*"\)'
check "the app got an input with it" '^\[host\] event  input ".*[^ -~"].*"'
check "the app got the submit" '^\[host\] event  submit ".*[^ -~"].*"'
echo "[ime-check] log: $log"
[ $fails -eq 0 ] && echo "[ime-check] all passed" || echo "[ime-check] $fails failed"
[ $fails -eq 0 ]
