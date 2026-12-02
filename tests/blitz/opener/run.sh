#!/bin/sh
# The opener in a real window (OP3): tests/blitz/opener/check.py presses the buttons of
# opener.roc over AT-SPI, with fake tools alone on the app's PATH, in a private, isolated
# session (tests/dvui/a11y/private-session.sh), as the a11y check. (The checks with no window
# run in tests/blitz/real/run.sh.)
#
#   tests/blitz/opener/run.sh OPENER_BIN
#
# Exit 0 pass, 1 fail, 77 skip (no display, no dbus-run-session, no AT-SPI bus launcher, no
# python3-gi Atspi).
here=$(cd "$(dirname "$0")" && pwd)
bin=${1:?usage: run.sh OPENER_BIN}
case $bin in /*) ;; *) bin=$(pwd)/$bin ;; esac
tmp=${TMPDIR:?run.sh needs TMPDIR (scripts/blitz.sh sets it)}
exec sh "$here/../../dvui/a11y/private-session.sh" "$tmp/opener-session" python3 -I -B "$here/check.py" window "$bin"
