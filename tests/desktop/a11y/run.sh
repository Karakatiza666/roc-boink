#!/bin/sh
# The AT-SPI check of the desktop platform (milestone M6): tests/desktop/a11y/check.py on
# the apps in BIN_DIR, in a private, isolated session, so turning AT-SPI on for the check
# never reaches the user's session bus, a11y bus, settings, runtime directory or files.
# The windows open on this display and close themselves.
#
#   tests/desktop/a11y/run.sh BIN_DIR
#
# Isolation (milestone M7; docs/gpu/blitz-design.md 12, M7): tests/dvui/a11y/
# private-session.sh (a private D-Bus session whose only service is the AT-SPI launcher,
# `env -i` with a private HOME, XDG and runtime directories, GSETTINGS_BACKEND=memory; the
# user's dconf database must be unchanged afterwards). Python runs with -B: the import of
# tests/dvui/a11y/atspi.py writes no bytecode into the tree.
#
# Exit 0 pass, 1 fail, 77 skip (no display, no dbus-run-session, no AT-SPI bus launcher,
# no python3-gi Atspi).
here=$(cd "$(dirname "$0")" && pwd)
bin=${1:?usage: run.sh BIN_DIR}
case $bin in /*) ;; *) bin=$(pwd)/$bin ;; esac
tmp=${TMPDIR:?run.sh needs TMPDIR (scripts/desktop.sh sets it)}
exec sh "$here/../../dvui/a11y/private-session.sh" "$tmp/a11y-session" python3 -I -B "$here/check.py" "$bin"
