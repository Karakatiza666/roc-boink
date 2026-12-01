#!/bin/sh
# Real windows on Wayland (BL1): tests/blitz/wayland/check.py runs the counter and the template
# TodoMVC in the compositor of WAYLAND_DISPLAY, in a private, isolated session
# (tests/dvui/a11y/private-session.sh), as the a11y check. Only inside scripts/hidden-display.sh
# --wayland: check.py refuses any other compositor.
#
#   tests/blitz/wayland/run.sh COUNTER_BIN TODOMVC_BIN
#
# Exit 0 pass, 1 fail, 77 skip (no display, no dbus-run-session, no AT-SPI bus launcher, no
# python3-gi Atspi).
here=$(cd "$(dirname "$0")" && pwd)
counter=${1:?usage: run.sh COUNTER_BIN TODOMVC_BIN}
todomvc=${2:?usage: run.sh COUNTER_BIN TODOMVC_BIN}
case $counter in /*) ;; *) counter=$(pwd)/$counter ;; esac
case $todomvc in /*) ;; *) todomvc=$(pwd)/$todomvc ;; esac
tmp=${TMPDIR:?run.sh needs TMPDIR (scripts/blitz.sh sets it)}
exec sh "$here/../../dvui/a11y/private-session.sh" "$tmp/wayland-session" python3 -I -B "$here/check.py" "$counter" "$todomvc"
