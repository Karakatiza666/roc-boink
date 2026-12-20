#!/bin/sh
# The arithmetic of a turn of the macOS animation player (AN13): AnimTurn.swift and its test with swiftc.
# It needs no AppKit, so it runs on Linux and on the Mac runner. No swiftc: skipped, unless MACOS_ANIM_TURN_REQUIRED=1.
set -eu
cd "$(dirname "$0")/.."
if ! command -v swiftc >/dev/null 2>&1; then
	if [ "${MACOS_ANIM_TURN_REQUIRED:-0}" = 1 ]; then echo "macos-anim-turn: no swiftc" >&2; exit 1; fi
	echo "[macos-anim-turn] SKIP: no swiftc"
	exit 0
fi
OUT=.tmp/macos-anim-turn
mkdir -p "$OUT"
swiftc -swift-version 6 -Onone -module-cache-path "$OUT/modules" \
	platforms/macos/host/AnimTurn.swift tests/macos/anim_turn/main.swift -o "$OUT/anim-turn"
"$OUT/anim-turn"
