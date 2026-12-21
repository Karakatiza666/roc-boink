#!/usr/bin/env bash
# The window check of the Blitz release smoke (scripts/package-blitz.sh window-check, the last
# part of `smoke`) runs on a hidden display, never on the caller's, and says so when it
# cannot run. The caller's DISPLAY, WAYLAND_DISPLAY, DBUS_SESSION_BUS_ADDRESS and XAUTHORITY
# are set to fake values here (a display number and a Wayland socket nothing serves, a bus
# and a cookie file that do not exist), never to the real ones.
#   1. The check passes on the hidden display (scripts/hidden-display.sh), and the windows
#      example gets none of the four fake values: EXE runs through a wrapper that writes its
#      environment to a file and then starts the real one.
#   2. With HIDDEN_DISPLAY set to a stand-in that exits 77 with the wrapper's skip line (as
#      scripts/hidden-display.sh does without Xvfb), the check exits 77 with a
#      `[release-smoke] skip:` line that gives the reason, and the example does not run.
#   3. The same with RELEASE_GATE=1 fails (exit 1).
#
#   tests/release/smoke_window_test.sh [EXE]
#
# EXE: a build of examples/blitz/windows_l3/windows.roc; by default `scripts/blitz.sh build` makes one
# (it builds the Blitz host when it is stale). Each run of the check has a time limit of
# 120 s, the build 400 s. Run it in a job slot (scripts/ci.sh blitz-release-smoke does).
set -uo pipefail
root=$(cd "$(dirname "$0")/../.." && pwd)
cd "$root" || exit 2
work=$root/.tmp/smoke-window-test
rm -rf "$work"
mkdir -p "$work/tmp"
export TMPDIR=$work/tmp
say() { echo "[smoke-window-test] $*"; }

exe=${1:-}
if [ -z "$exe" ]; then
	exe=$(timeout 400 env ROC="${ROC:-tools/roc/roc}" scripts/blitz.sh build examples/blitz/windows_l3/windows.roc) || { say "FAIL: examples/blitz/windows_l3/windows.roc did not build"; exit 1; }
fi
[ -x "$exe" ] || { say "FAIL: no executable $exe"; exit 1; }

# The fake session: nothing serves these, so a window opened with them could not show.
fake_display=:93
fake_wayland=hd2-smoke-no-such-wayland
rt=${XDG_RUNTIME_DIR:-/run/user/$(id -u)}
if [ -e /tmp/.X11-unix/X93 ] || grep -qs ' @/tmp/.X11-unix/X93$' /proc/net/unix; then
	say "FAIL: an X server serves $fake_display here; the test needs a number nothing serves"
	exit 1
fi
[ ! -e "$rt/$fake_wayland" ] || { say "FAIL: $rt/$fake_wayland exists"; exit 1; }
fake=(DISPLAY=$fake_display WAYLAND_DISPLAY=$fake_wayland
	DBUS_SESSION_BUS_ADDRESS=unix:path=$work/no-bus XAUTHORITY=$work/no-xauthority)

# The example's environment, NUL separated, then the example itself.
wrap=$work/windows
printf '#!/bin/sh\nenv -0 > %q\nexec %q "$@"\n' "$work/windows.env" "$(cd "$(dirname "$exe")" && pwd)/$(basename "$exe")" > "$wrap"
chmod +x "$wrap"

fails=0
bad() { say "FAIL: $*"; fails=$((fails + 1)); }

# 1. On the hidden display.
code=0
timeout 120 env -u HIDDEN_DISPLAY -u RELEASE_GATE "${fake[@]}" scripts/package-blitz.sh window-check "$wrap" > "$work/pass.out" 2>&1 || code=$?
sed 's/^/[smoke-window-test]   /' "$work/pass.out" | grep -F '[release-smoke]'
line=$(grep -m1 '^\[release-smoke\] windows: three OS windows opened, idle, closed on a hidden display (Xvfb :[0-9]*' "$work/pass.out")
hidden=
if [ ! -f "$work/windows.env" ]; then
	bad "the windows example did not run"
else
	hidden=$(grep -zo '^DISPLAY=.*' "$work/windows.env" | tr -d '\0')
	for kv in "${fake[@]}"; do
		if grep -zqx -- "$kv" "$work/windows.env"; then bad "the windows example got the caller's $kv"; fi
	done
	if grep -zq '^WAYLAND_DISPLAY=' "$work/windows.env"; then bad "the windows example got a WAYLAND_DISPLAY on an X display"; fi
	case $hidden in DISPLAY=:[0-9]*) ;; *) bad "the windows example had no hidden display (${hidden:-no DISPLAY})" ;; esac
fi
if [ $code -ne 0 ] || [ -z "$line" ]; then
	bad "the window check did not pass on the hidden display (exit $code; log $work/pass.out)"
	tail -n 12 "$work/pass.out"
fi
[ $fails -ne 0 ] || say "ok: the window check passed on the hidden display ($hidden), with none of the caller's DISPLAY, WAYLAND_DISPLAY, DBUS_SESSION_BUS_ADDRESS, XAUTHORITY"

# 2. and 3. No hidden display: a stand-in for scripts/hidden-display.sh that skips as it does.
stand_in=$work/no-hidden-display
printf '#!/bin/sh\necho "hidden-display: skip: no Xvfb (stand-in of tests/release/smoke_window_test.sh)" >&2\nexit 77\n' > "$stand_in"
chmod +x "$stand_in"
for gate in "" 1; do
	rm -f "$work/windows.env"
	code=0
	timeout 120 env "${fake[@]}" HIDDEN_DISPLAY="$stand_in" RELEASE_GATE="$gate" scripts/package-blitz.sh window-check "$wrap" > "$work/skip$gate.out" 2>&1 || code=$?
	sed 's/^/[smoke-window-test]   /' "$work/skip$gate.out" | grep -F '[release-smoke]'
	[ ! -f "$work/windows.env" ] || bad "the windows example ran with no hidden display${gate:+ (RELEASE_GATE=1)}"
	if [ -z "$gate" ]; then
		if [ $code -eq 77 ] && grep -qx '\[release-smoke\] skip: windows in a window: no hidden display (no Xvfb (stand-in of tests/release/smoke_window_test.sh))' "$work/skip.out"; then
			say "ok: with no hidden display the check says it skipped and why (exit 77)"
		else
			bad "with no hidden display the check did not say it skipped, with the reason (exit $code; log $work/skip.out)"
		fi
	elif [ $code -eq 1 ] && grep -q '^\[release-smoke\] FAIL: windows in a window: no hidden display (no Xvfb (stand-in .*)) (RELEASE_GATE=1)$' "$work/skip1.out"; then
		say "ok: with RELEASE_GATE=1 no hidden display fails the check"
	else
		bad "with RELEASE_GATE=1 no hidden display did not fail the check (exit $code; log $work/skip1.out)"
	fi
done

say "$([ $fails -eq 0 ] && echo pass || echo "fail: $fails")"
[ $fails -eq 0 ]
