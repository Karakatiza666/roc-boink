#!/bin/sh
# Run an AT-SPI check in a private, isolated session, so turning AT-SPI on for it
# (org.a11y.Status IsEnabled, which AccessKit waits for) never reaches the user's session
# bus, a11y bus, settings, runtime directory or files. Shared by the DVUI window step
# (tests/dvui/window/run.sh -> tests/dvui/a11y/atspi.py) and the desktop platform's
# check (tests/desktop/a11y/run.sh -> check.py).
#
#   private-session.sh WORK_DIR COMMAND [ARGS...]
#
# - A private D-Bus session from our own bus configuration: its only service is the AT-SPI
#   bus launcher (no dconf-service, no xdg-desktop-portal, no document portal: the
#   standard session service directories are not listed, so nothing else can be
#   activated on it).
# - A clean environment (`env -i`): a private HOME, XDG_CONFIG_HOME, XDG_DATA_HOME,
#   XDG_CACHE_HOME and XDG_RUNTIME_DIR under WORK_DIR, GSETTINGS_BACKEND=memory, no
#   DBUS_SESSION_BUS_ADDRESS, AT_SPI_BUS_ADDRESS or GIO module paths from the caller.
#   The display is reached by absolute paths (WAYLAND_DISPLAY as a socket path,
#   XAUTHORITY as a file), and only COMMAND sees it: the bus and the services it starts
#   get no DISPLAY (the AT-SPI launcher sets an X root window property when it has one).
#   COMMAND gets SHP_PRIVATE_BUS=1 and SHP_A11Y_HOME (its HOME); the checks refuse to run
#   without them. TMPDIR is passed on.
# - Afterwards the user's dconf database must be unchanged (mtime and SHA-256), else
#   the run fails.
#
# COMMAND's stderr goes to WORK_DIR/check.err (shown on a failure). Exit: COMMAND's (0
# pass, 1 fail, 77 skip), 1 when dconf changed, 77 when there is no display, no
# dbus-run-session or no AT-SPI bus launcher.
work=${1:?usage: private-session.sh WORK_DIR COMMAND [ARGS...]}
shift
[ $# -gt 0 ] || { echo "usage: private-session.sh WORK_DIR COMMAND [ARGS...]"; exit 2; }
case $work in /*) ;; *) work=$(pwd)/$work ;; esac
# The bus socket is WORK_DIR/run/dbus-XXXXXXXXXX; a Unix socket path has at most 107 bytes.
if [ ${#work} -gt 80 ]; then echo "[a11y] FAIL: the work directory $work is too long for the bus socket (at most 80 bytes)"; exit 1; fi
if [ -z "${DISPLAY:-}" ] && [ -z "${WAYLAND_DISPLAY:-}" ]; then echo "[a11y] skip: no display"; exit 77; fi
command -v dbus-run-session > /dev/null || { echo "[a11y] skip: no dbus-run-session"; exit 77; }
launcher=
for p in /usr/libexec/at-spi-bus-launcher /usr/lib/at-spi2-core/at-spi-bus-launcher /usr/lib/at-spi-bus-launcher; do
	[ -x "$p" ] && { launcher=$p; break; }
done
[ -n "$launcher" ] || { echo "[a11y] skip: no at-spi-bus-launcher"; exit 77; }

dconf=${XDG_CONFIG_HOME:-$HOME/.config}/dconf/user
stamp() {
	if [ ! -f "$1" ]; then echo none; return; fi
	if command -v sha256sum > /dev/null; then h=$(sha256sum < "$1"); else h=$(shasum -a 256 < "$1"); fi
	echo "$(stat -c '%Y.%y' "$1" 2> /dev/null || stat -f '%m' "$1") $(echo "$h" | cut -c1-64)"
}
before=$(stamp "$dconf")

rm -rf "$work"
mkdir -p "$work/run" "$work/home/.config" "$work/home/.local/share" "$work/home/.cache" "$work/services" "$work/tmp"
chmod 700 "$work/run"
cat > "$work/services/org.a11y.Bus.service" <<-EOF
	[D-BUS Service]
	Name=org.a11y.Bus
	Exec=$launcher
EOF
cat > "$work/session.conf" <<-EOF
	<!DOCTYPE busconfig PUBLIC "-//freedesktop//DTD D-Bus Bus Configuration 1.0//EN"
	 "http://www.freedesktop.org/standards/dbus/1.0/busconfig.dtd">
	<busconfig>
	  <type>session</type>
	  <keep_umask/>
	  <listen>unix:dir=$work/run</listen>
	  <auth>EXTERNAL</auth>
	  <servicedir>$work/services</servicedir>
	  <policy context="default">
	    <allow send_destination="*" eavesdrop="true"/>
	    <allow eavesdrop="true"/>
	    <allow own="*"/>
	  </policy>
	</busconfig>
EOF

# The display, by absolute paths (the private XDG_RUNTIME_DIR has no Wayland socket).
wayland=
if [ -n "${WAYLAND_DISPLAY:-}" ]; then
	case $WAYLAND_DISPLAY in /*) wayland=$WAYLAND_DISPLAY ;; *) wayland=${XDG_RUNTIME_DIR:-/run/user/$(id -u)}/$WAYLAND_DISPLAY ;; esac
fi
xauth=${XAUTHORITY:-$HOME/.Xauthority}

# The bus (and the launcher and registry it starts) gets the private environment only;
# COMMAND gets the display on top of it.
env -i PATH=/usr/local/bin:/usr/bin:/bin LANG=C.UTF-8 TMPDIR="${TMPDIR:-$work/tmp}" \
	HOME="$work/home" XDG_CONFIG_HOME="$work/home/.config" XDG_DATA_HOME="$work/home/.local/share" \
	XDG_CACHE_HOME="$work/home/.cache" XDG_RUNTIME_DIR="$work/run" \
	GSETTINGS_BACKEND=memory NO_AT_BRIDGE=1 \
	dbus-run-session --config-file="$work/session.conf" -- \
	env ${DISPLAY:+DISPLAY="$DISPLAY"} ${wayland:+WAYLAND_DISPLAY="$wayland"} XAUTHORITY="$xauth" \
	SHP_PRIVATE_BUS=1 SHP_A11Y_HOME="$work/home" \
	"$@" 2> "$work/check.err"
code=$?

after=$(stamp "$dconf")
if [ "$before" != "$after" ]; then
	echo "[a11y] FAIL: the user's dconf database ($dconf) changed during the check: $before -> $after"
	code=1
fi
if [ $code -ne 0 ] && [ $code -ne 77 ]; then tail -20 "$work/check.err"; fi
exit $code
