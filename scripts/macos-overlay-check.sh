#!/bin/bash
# The Swift overlay check of the macOS host: libhost.a must need no symbol of the CoreGraphics,
# Foundation, AppKit or QuartzCore Swift overlays, which are no link inputs (an app's link
# would fail, e.g. `undefined symbol: _$s12CoreGraphics7CGFloatVMn`, the CGFloat metadata a
# CGFloat in a generic or an existential needs; docs/BOINK_MACOS_HANDOVER.md 1.6).
#
# usage: scripts/macos-overlay-check.sh LIBHOST.a    `nm -u` of the archive; fails, printing
#                                                     the symbols, when one is an overlay's
#        scripts/macos-overlay-check.sh --self-test  the filter on a fake nm listing: a line
#                                                     with the CGFloat metadata must fail, a
#                                                     clean listing must pass
set -u
PATTERN='\$s12CoreGraphics|\$s10Foundation|\$s6AppKit|\$s11QuartzCore'

# filter: the overlay symbols of an `nm -u` listing on stdin; exit 1 when there is one.
filter() {
	local hits
	hits=$(grep -E "$PATTERN" | sort -u)
	if [ -n "$hits" ]; then
		echo "macos-overlay-check: FAIL: libhost.a needs Swift overlay symbols, which the host does not link (convert CGFloat to Double at once; docs/BOINK_MACOS_HANDOVER.md 1.6):"
		echo "$hits" | sed 's/^/  /'
		return 1
	fi
	return 0
}

case "${1:-}" in
--self-test)
	if printf '                 U _$s12CoreGraphics7CGFloatVMn\n                 U _swift_retain\n' | filter > /dev/null; then
		echo "macos-overlay-check: self-test FAIL: the CGFloat metadata line passed"
		exit 1
	fi
	if ! printf '                 U _swift_retain\n                 U _$sSo6CGRectVMa\n' | filter; then
		echo "macos-overlay-check: self-test FAIL: a clean listing failed"
		exit 1
	fi
	echo "macos-overlay-check: self-test ok (the overlay line fails, a clean listing passes)"
	;;
"" | -h | --help)
	sed -n '2,12p' "$0" | sed 's/^# \{0,1\}//'
	exit 2
	;;
*)
	[ -f "$1" ] || { echo "macos-overlay-check: no such file: $1" >&2; exit 2; }
	listing=$(nm -u "$1") || { echo "macos-overlay-check: nm -u $1 failed" >&2; exit 2; }
	echo "$listing" | filter || exit 1
	echo "macos-overlay-check: ok ($1 needs no Swift overlay symbol)"
	;;
esac
