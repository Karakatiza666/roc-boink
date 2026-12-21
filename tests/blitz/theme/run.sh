#!/bin/sh
# The system colour scheme in real windows (desktop work queue Q6a, docs/gpu/blitz-design.md
# 12): tests/blitz/theme/check.py runs the todos binary against a fake XDG desktop portal
# (python3-gi, `org.freedesktop.portal.Settings` with `color-scheme`) on a private D-Bus
# session, so nothing reaches the user's session bus, portal or settings. The windows open
# on this display and close themselves; nothing is injected.
#
#   tests/blitz/theme/run.sh TODOS_BIN [SCHEME_BIN]
#
# SCHEME_BIN (examples/blitz/scheme_l3/scheme.roc, Q6b M2): also the values Roc gets from
# Html.on_scheme and Html.on_reduced_motion.
#
# Isolation: tests/dvui/a11y/private-session.sh (a private bus whose only service is the
# AT-SPI launcher, no xdg-desktop-portal; `env -i` with a private HOME and XDG
# directories, GSETTINGS_BACKEND=memory; the user's dconf database must be unchanged
# afterwards). The fake portal is check.py itself, owning org.freedesktop.portal.Desktop
# on that bus while a case runs.
#
# Exit 0 pass, 1 fail, 77 skip (no display, no dbus-run-session, no AT-SPI bus launcher,
# no python3-gi).
here=$(cd "$(dirname "$0")" && pwd)
bin=${1:?usage: run.sh TODOS_BIN [SCHEME_BIN]}
case $bin in /*) ;; *) bin=$(pwd)/$bin ;; esac
scheme=${2:-}
case $scheme in /* | "") ;; *) scheme=$(pwd)/$scheme ;; esac
tmp=${TMPDIR:?run.sh needs TMPDIR (scripts/blitz.sh sets it)}
exec sh "$here/../../dvui/a11y/private-session.sh" "$tmp/theme-session" python3 -I -B "$here/check.py" "$bin" ${scheme:+"$scheme"}
