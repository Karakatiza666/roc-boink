#!/bin/sh
# The Swift core of the iOS host (docs/MOBILE_ANIMATION_DESIGN.md 9), for zig build ios-core-test.
#   scripts/ios-core.sh test LIB   compile platforms/ios/host/Core (no SwiftUI, no UIKit) and its tests with swiftc
#                                  against LIB (libboink_anim.a for this host) and run them from the repository root
# Needs swiftc 6 (Swift for Linux or Xcode). No swiftc: skipped, unless IOS_CORE_REQUIRED=1. Build files: .tmp/ios-core.
set -eu
cd "$(dirname "$0")/.."
case "${1:-}" in
test)
	[ $# = 2 ] || { echo "usage: $0 test LIB" >&2; exit 2; }
	if ! command -v swiftc >/dev/null 2>&1; then
		if [ "${IOS_CORE_REQUIRED:-0}" = 1 ]; then echo "ios-core: no swiftc" >&2; exit 1; fi
		echo "[ios-core] SKIP: no swiftc"
		exit 0
	fi
	LIB=$(realpath "$2")
	OUT=.tmp/ios-core
	mkdir -p "$OUT"
	echo "[ios-core] swiftc $(swiftc --version 2>&1 | head -1)"
	# Ordered by name: the Core, then its tests (main.swift is the entry).
	swiftc -swift-version 6 -Onone -module-cache-path "$OUT/modules" -import-objc-header hostlib/anim/boink_anim.h \
		platforms/ios/host/Core/*.swift platforms/ios/host/Core/Tests/*.swift "$LIB" -lm -o "$OUT/ios-core-test"
	rm -rf "$OUT/cases"
	python3 -I tests/ios/cases.py "$OUT/cases"
	"$OUT/ios-core-test"
	;;
*)
	echo "usage: $0 test LIB" >&2
	exit 2
	;;
esac
