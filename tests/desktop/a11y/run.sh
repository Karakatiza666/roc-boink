#!/bin/sh
# The AT-SPI check of the desktop platform (milestone M6): tests/desktop/a11y/check.py on
# the apps in BIN_DIR, in a private D-Bus session with an in-memory GSettings backend, so
# turning AT-SPI on for the check never reaches the user's session bus, a11y bus or
# settings (the a11y bus launcher stores IsEnabled in GSettings). The windows open on this
# display and close themselves. Afterwards the user's dconf database must be unchanged.
#
#   tests/desktop/a11y/run.sh BIN_DIR
#
# Exit 0 pass, 1 fail, 77 skip (no display, no dbus-run-session, no AT-SPI bus launcher,
# no python3-gi Atspi).
here=$(cd "$(dirname "$0")" && pwd)
bin=${1:?usage: run.sh BIN_DIR}
if [ -z "${DISPLAY:-}" ] && [ -z "${WAYLAND_DISPLAY:-}" ]; then echo "[a11y] skip: no display"; exit 77; fi
command -v dbus-run-session > /dev/null || { echo "[a11y] skip: no dbus-run-session"; exit 77; }
[ -x /usr/libexec/at-spi-bus-launcher ] || ls /usr/lib/at-spi2-core/at-spi-bus-launcher > /dev/null 2>&1 || { echo "[a11y] skip: no at-spi-bus-launcher"; exit 77; }
dconf=${XDG_CONFIG_HOME:-$HOME/.config}/dconf/user
before=$(stat -c '%Y %s' "$dconf" 2> /dev/null || echo none)
log=${TMPDIR:-/nonexistent}/a11y-desktop.err
mkdir -p "$(dirname "$log")"
# The private bus starts its own a11y bus and registry; their chatter goes to the log.
env -u AT_SPI_BUS_ADDRESS GSETTINGS_BACKEND=memory SHP_PRIVATE_BUS=1 NO_AT_BRIDGE=1 \
	dbus-run-session -- python3 -I "$here/check.py" "$bin" 2> "$log"
code=$?
after=$(stat -c '%Y %s' "$dconf" 2> /dev/null || echo none)
if [ "$before" != "$after" ]; then
	echo "[a11y] FAIL: the user's dconf database ($dconf) changed during the check"
	code=1
fi
if [ $code -ne 0 ] && [ $code -ne 77 ]; then tail -20 "$log"; fi
exit $code
