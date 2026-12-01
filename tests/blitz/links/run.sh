#!/bin/sh
# Links in a real window (DF5, OP2, LK1): tests/blitz/links/check.py clicks links of links.roc
# over AT-SPI and presses Enter on them, with a fake `xdg-open` that writes its arguments down.
# Only that program is on the app's PATH, so nothing is opened on any desktop. In a private,
# isolated session (tests/dvui/a11y/private-session.sh), as the a11y check.
#
#   tests/blitz/links/run.sh LINKS_BIN
#
# Exit 0 pass, 1 fail, 77 skip (no display, no dbus-run-session, no AT-SPI bus launcher, no
# python3-gi Atspi).
here=$(cd "$(dirname "$0")" && pwd)
bin=${1:?usage: run.sh LINKS_BIN}
case $bin in /*) ;; *) bin=$(pwd)/$bin ;; esac
tmp=${TMPDIR:?run.sh needs TMPDIR (scripts/blitz.sh sets it)}
exec sh "$here/../../dvui/a11y/private-session.sh" "$tmp/links-session" python3 -I -B "$here/check.py" "$bin"
