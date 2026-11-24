#!/bin/sh
# The accessibility check of the desktop platform on macOS (milestone M7; written on Linux,
# not run yet): the counter and windows examples read and acted on over the macOS
# Accessibility API (AccessKit's macOS adapter), through System Events from JXA, as
# tests/desktop/a11y/check.py does over AT-SPI on Linux.
#
#   tests/desktop/macos/ax-check.sh BIN_DIR      (BIN_DIR has counter and windows)
#
# The terminal running it needs the Accessibility permission (System Settings, Privacy
# and Security, Accessibility). Exit 0 pass, 1 fail. The apps close themselves
# (--boink-exit-after) and are killed at the end; every wait has a time limit.
set -u
BIN=${1:?BIN_DIR}
FAILS=0
JXA=$(cd "$(dirname "$0")" && pwd)/ax.js

ax() { osascript -l JavaScript "$JXA" "$@"; }

check() { # name exe args... ; the JXA mode is the name
	name=$1
	shift
	"$@" --boink-exit-after 40000 > "${TMPDIR:-.}/ax-$name.log" 2>&1 &
	pid=$!
	if out=$(ax "$name" "$pid" 2>&1); then
		echo "[ax] $out"
	else
		echo "[ax] FAIL $name: $out"
		FAILS=$((FAILS + 1))
	fi
	kill "$pid" 2> /dev/null
	wait "$pid" 2> /dev/null
}

check counter "$BIN/counter"
check windows "$BIN/windows" prefs bare
[ "$FAILS" -eq 0 ] || { echo "[ax] $FAILS failure(s)"; exit 1; }
echo "[ax] macOS Accessibility: pass"
