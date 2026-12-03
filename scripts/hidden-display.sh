#!/usr/bin/env bash
# Run COMMAND on a hidden display (X: Xvfb; with --wayland: weston) in a sandbox that cannot reach the user's
# session. The Blitz platform's window checks (ci steps blitz-window, blitz-windows,
# blitz-dev-window, blitz-a11y, blitz-wayland) open real windows, start D-Bus services and turn AT-SPI
# on; run on the user's display they would show windows on the desktop, write sockets in
# the real /tmp and runtime directory, and talk to the user's session bus, a11y bus,
# notifications, browser or file chooser. Here they do none of that: no window on the
# user's desktop, no socket or lock outside the sandbox, no call to the user's session.
#
#   scripts/hidden-display.sh [--timeout N] [--wayland] [--gpu] [--ro-bind SRC DEST]... -- COMMAND [ARG...]
#
#   --timeout N          COMMAND's time limit in seconds (default and maximum 600); Xvfb's
#                        is N + 30
#   --wayland            a headless Wayland compositor (weston) in place of Xvfb: no X server in
#                        the sandbox, no DISPLAY; WAYLAND_DISPLAY is weston's socket
#   --gpu                keep the real Vulkan drivers and /dev (default: lavapipe, no /dev/dri)
#   --ro-bind SRC DEST   SRC read-only at DEST in the sandbox (bwrap --ro-bind; DEST is made
#                        when missing), e.g. the Roc package cache into a private HOME's
#                        cache, since the sandbox has no network to download it
#
# It takes no job slot: run it inside one, e.g.
#   scripts/job.sh medium -- scripts/hidden-display.sh -- scripts/blitz.sh window
# (scripts/ci.sh does this for the four window steps.)
#
# What it does:
# - bwrap (bubblewrap) sandbox: the whole file system as it is (the repository and ~/.cargo
#   stay writable at their own paths, job.sh's locks in .tmp/ still count), with
#   - /tmp = RUN/tmp (RUN is a new directory under the repository's .tmp/hidden-display/,
#     or HIDDEN_DISPLAY_DIR), so Xvfb's /tmp/.X11-unix/X<N> and /tmp/.X<N>-lock are
#     written there, never in the real /tmp;
#   - the real runtime directory (/run/user/<uid>: the user's Wayland socket, D-Bus session
#     bus, at-spi bus, pipewire, ssh/gpg agents) covered by the empty RUN/runtime;
#   - /run/dbus (the system bus socket) covered by an empty tmpfs;
#   - a new network namespace (only lo, which bwrap brings up): abstract Unix sockets are
#     per network namespace, and Xlib/xcb try the abstract @/tmp/.X11-unix/X<N> first, so
#     without it a client could reach the user's Xwayland on the same number; D-Bus abstract
#     addresses would leak the same way. No window step needs the outside network once the
#     Blitz host is built (CARGO_NET_OFFLINE=true makes cargo say so plainly);
#   - new IPC (SysV shared memory, used by MIT-SHM between Xvfb and its clients) and PID
#     namespaces; this script's inner half is PID 1 there, so when it ends, everything in
#     the sandbox ends with it (and --die-with-parent when the outer half dies);
#   - /dev: a minimal one without /dev/dri (software rendering only) unless --gpu.
# - Xvfb with a time limit (timeout), on a display number the host does not use (from :10
#   up), -displayfd (the number is read when the server is ready, no polling), -nolisten tcp;
#   stopped by its PID (the timeout's, which relays the signal) on every exit path.
# - With --wayland, weston in Xvfb's place: --backend=headless (no input devices), its own
#   configuration file and HOME in RUN (the user's weston.ini is not read), desktop-shell (each
#   window at the size it asks for; no panel, lock or animations), no Xwayland, the
#   pixman renderer, its socket `hidden-wayland` in the private runtime directory; the same time
#   limit, stopped by its PID in the same way. It is ready when its systemd-notify module says so
#   on a notify socket in the private runtime directory (no polling). Its log is RUN/weston.log.
# - COMMAND under dbus-run-session with a bus configuration of its own: its only
#   activatable service is the AT-SPI bus launcher (the system's session.conf would let
#   a call start dconf-service, xdg-desktop-portal, gnome-keyring, snapd's agent, ...).
#   A COMMAND that starts its own private bus (tests/dvui/a11y/private-session.sh: env -i
#   and a second dbus-run-session) nests inside it.
# - The environment: every variable that points at the user's session is unset
#   (the caller's WAYLAND_DISPLAY, DISPLAY, XAUTHORITY, DBUS_SESSION_BUS_ADDRESS, AT_SPI_BUS_ADDRESS,
#   SESSION_MANAGER, GNOME_*, XDG_SESSION_*, agents' sockets, input methods, ...; also any
#   other whose value names the runtime directory or an X socket), the VS Code snap's
#   overrides are put back (X_VSCODE_SNAP_ORIG), then DISPLAY=:<N> and an empty XAUTHORITY
#   are set (with --wayland, WAYLAND_DISPLAY alone), TMPDIR=/tmp/tmp, GSETTINGS_BACKEND=memory (no GIO program writes the user's
#   dconf database), NO_AT_BRIDGE=1 and GTK_MODULES unset (a GTK program would not load
#   atk-bridge; libatspi users such as the a11y check are not affected), GTK_USE_PORTAL=0
#   (moot: no portal on the bus; GTK's own default outside snaps and flatpaks).
# - Stubs for xdg-open, xdg-email, x-www-browser, sensible-browser, a $BROWSER, notify-send,
#   zenity, kdialog and gio, first in PATH and bound over the system's files of those names
#   (so `env -i PATH=/usr/bin:/bin xdg-open` is caught too): each appends its call to
#   RUN/stub-calls.log and exits 1. The calls are printed at the end. gdbus is not stubbed:
#   the a11y check uses it, and it reaches only the private bus.
# - Vulkan: lavapipe (VK_DRIVER_FILES and the older VK_ICD_FILENAMES), because Xvfb has no
#   DRI3; LIBGL_ALWAYS_SOFTWARE=1 for a GL fallback. One line says which driver it used.
#
# Exit: COMMAND's status; 77 with a `hidden-display: skip: REASON` line when Xvfb (weston with
# --wayland, and its systemd-notify module), bwrap,
# dbus-run-session or lavapipe is missing or bwrap cannot make its namespaces here; 1 when
# Xvfb or weston does not start. RUN/tmp and RUN/runtime are removed at the end (HIDDEN_DISPLAY_KEEP=1
# keeps them); RUN/xvfb.log and RUN/stub-calls.log stay, and RUN directories older than 7
# days are removed. Test-only: HIDDEN_DISPLAY_NO_X=1 runs everything but Xvfb or weston (no display),
# to probe the sandbox itself; with --wayland, HIDDEN_DISPLAY_NO_SOCKET=1 takes weston's socket away
# once it is ready (WAYLAND_DISPLAY still names it), the control of the Wayland window steps (WL1):
# a window that cannot reach the compositor must fail, with no X server to fall back to.
set -u
self=$(cd "$(dirname "$0")" && pwd)/$(basename "$0")
say() { echo "hidden-display: $*" >&2; }
skip() { say "skip: $*"; exit 77; }
LVP=/usr/share/vulkan/icd.d/lvp_icd.json

# ---------------------------------------------------------------------------------------
# Inside the sandbox (PID 1 of its PID namespace): --inner -- COMMAND...
if [ "${1:-}" = --inner ]; then
	shift 2
	run=$HD_RUN tmo=$HD_TIMEOUT
	# The VS Code snap's overrides back to the session's values (GTK_PATH, GIO_MODULE_DIR,
	# LOCPATH, XDG_DATA_DIRS, ...), so the snap's libraries are not loaded by the system's.
	for v in $(compgen -e); do
		case $v in *_VSCODE_SNAP_ORIG)
			b=${v%_VSCODE_SNAP_ORIG}
			if [ -n "${!v}" ]; then export "$b=${!v}"; else unset "$b"; fi
			unset "$v" ;;
		esac
	done
	# The user's session: display, buses, session manager, agents, input methods, systemd's
	# and VS Code's and Claude Code's sockets.
	unset WAYLAND_DISPLAY WAYLAND_SOCKET DISPLAY XAUTHORITY DBUS_SESSION_BUS_ADDRESS \
		DBUS_SYSTEM_BUS_ADDRESS AT_SPI_BUS_ADDRESS SESSION_MANAGER DESKTOP_SESSION GDMSESSION \
		GNOME_SETUP_DISPLAY GNOME_DESKTOP_SESSION_ID GNOME_KEYRING_CONTROL GNOME_TERMINAL_SCREEN \
		GNOME_TERMINAL_SERVICE XDG_SESSION_TYPE XDG_SESSION_CLASS XDG_SESSION_DESKTOP XDG_SESSION_ID \
		XDG_SESSION_PATH XDG_SESSION_EXTRA_DEVICE_ACCESS XDG_SEAT XDG_SEAT_PATH XDG_VTNR \
		XDG_CURRENT_DESKTOP XDG_MENU_PREFIX XDG_ACTIVATION_TOKEN DESKTOP_STARTUP_ID \
		SSH_AUTH_SOCK SSH_AGENT_PID SSH_ASKPASS GPG_AGENT_INFO GTK_MODULES GTK_IM_MODULE \
		QT_ACCESSIBILITY QT_IM_MODULE QT_IM_MODULES CLUTTER_IM_MODULE XMODIFIERS IM_CONFIG_ENTRY \
		GIO_LAUNCHED_DESKTOP_FILE GIO_LAUNCHED_DESKTOP_FILE_PID CHROME_DESKTOP GDK_BACKEND \
		PULSE_SERVER PIPEWIRE_REMOTE NOTIFY_SOCKET LISTEN_FDS LISTEN_PID JOURNAL_STREAM \
		INVOCATION_ID MANAGERPID MANAGERPIDFDID SYSTEMD_EXEC_PID MEMORY_PRESSURE_WATCH \
		MEMORY_PRESSURE_WRITE GIT_ASKPASS VSCODE_GIT_IPC_HANDLE VSCODE_GIT_ASKPASS_NODE \
		VSCODE_GIT_ASKPASS_MAIN VSCODE_GIT_ASKPASS_EXTRA_ARGS CLAUDE_CODE_MESSAGING_SOCKET \
		CLAUDE_CODE_MESSAGING_TOKEN CLAUDE_CODE_SSE_PORT
	# Any other variable that names the runtime directory, an X socket or a bus address.
	for v in $(compgen -e); do
		case $v in XDG_RUNTIME_DIR | HD_*) continue ;; esac
		case ${!v} in *"$HD_REAL_RT"* | */tmp/.X11-unix* | *unix:path=* | *unix:abstract=* | *unix:tmpdir=*)
			unset "$v"; echo "$v" >> "$run/unset-extra.txt" ;;
		esac
	done
	export XDG_RUNTIME_DIR=$HD_RT TMPDIR=/tmp/tmp XAUTHORITY=$run/xauthority
	export PATH=$run/bin:$PATH BROWSER=$run/bin/browser
	export GSETTINGS_BACKEND=memory NO_AT_BRIDGE=1 GTK_USE_PORTAL=0 CARGO_NET_OFFLINE=true
	if [ "$HD_GPU" = 0 ]; then
		export VK_DRIVER_FILES=$LVP VK_ICD_FILENAMES=$LVP LIBGL_ALWAYS_SOFTWARE=1
	fi

	xpid= xvfb= cpid= server=Xvfb
	stop() { # stop COMMAND, then the display server, each by the PID started here
		if [ -n "$cpid" ]; then kill -TERM "$cpid" 2> /dev/null; wait "$cpid" 2> /dev/null; cpid=; fi
		if [ -n "$xpid" ]; then
			# The server itself (the child of its timeout), else the timeout, which relays TERM.
			kill -TERM "${xvfb:-$xpid}" 2> /dev/null
			wait "$xpid" 2> /dev/null
			say "$server stopped (pid ${xvfb:-?}, TERM; its timeout pid $xpid ended with status $?)"
			xpid=
		fi
	}
	trap stop EXIT
	trap 'stop; exit 129' HUP
	trap 'stop; exit 130' INT
	trap 'stop; exit 143' TERM

	if [ "${HIDDEN_DISPLAY_NO_X:-}" = 1 ]; then
		say "HIDDEN_DISPLAY_NO_X=1: no display server (test-only)"
	elif [ "$HD_WAYLAND" = 1 ]; then
		server=weston
		unset XAUTHORITY
		# weston's systemd-notify module sends READY=1 here once its event loop runs. The reader
		# says `bound` first, so weston starts with the socket there.
		exec {nfd}< <(exec python3 -I -u -c '
import socket, sys
s = socket.socket(socket.AF_UNIX, socket.SOCK_DGRAM)
s.bind(sys.argv[1])
s.settimeout(30)
print("bound")
while b"READY=1" not in s.recv(4096).split(b"\n"):
    pass
print("ready")' "$XDG_RUNTIME_DIR/weston-notify" 2> /dev/null)
		line=
		read -r -t 30 -u "$nfd" line
		[ "$line" = bound ] || { say "FAIL: no notify socket for weston"; exit 1; }
		HOME=$run/weston XDG_CONFIG_HOME=$run/weston NOTIFY_SOCKET=$XDG_RUNTIME_DIR/weston-notify \
			timeout -k 5 $((tmo + 30)) weston --config="$run/weston/weston.ini" --backend=headless --renderer=pixman \
			--width=1920 --height=1080 --idle-time=0 --socket=hidden-wayland > "$run/weston.log" 2>&1 < /dev/null &
		xpid=$!
		line=
		read -r -t 30 -u "$nfd" line
		if [ "$line" != ready ]; then
			say "FAIL: weston did not start (log $run/weston.log):"
			tail -n 15 "$run/weston.log" >&2
			exit 1
		fi
		export WAYLAND_DISPLAY=hidden-wayland
		xvfb=$(tr -dc '0-9' < "/proc/$xpid/task/$xpid/children" 2> /dev/null)
		say "weston $XDG_RUNTIME_DIR/$WAYLAND_DISPLAY ready (its notify socket; weston pid ${xvfb:-?} under timeout pid $xpid, in the sandbox)"
		if [ "${HIDDEN_DISPLAY_NO_SOCKET:-}" = 1 ]; then
			mv "$XDG_RUNTIME_DIR/$WAYLAND_DISPLAY" "$XDG_RUNTIME_DIR/$WAYLAND_DISPLAY.away" || exit 1
			say "HIDDEN_DISPLAY_NO_SOCKET=1: weston's socket taken away (test-only): WAYLAND_DISPLAY names no socket, and there is no X server"
		fi
	else
		# -displayfd 1: Xvfb writes the display number to its stdout (this pipe) once it
		# accepts connections; EOF if it dies first. timeout relays our TERM to Xvfb.
		exec {xfd}< <(exec timeout -k 5 $((tmo + 30)) Xvfb ":$HD_DISPLAY" -displayfd 1 -nolisten tcp -screen 0 1920x1080x24 2> "$run/xvfb.log")
		xpid=$!
		n=
		read -r -t 30 -u "$xfd" n
		case $n in '' | *[!0-9]*)
			say "FAIL: Xvfb did not start (log $run/xvfb.log):"
			tail -n 15 "$run/xvfb.log" >&2
			exit 1 ;;
		esac
		export DISPLAY=:$n
		# Xvfb's own PID: the one child of its timeout (with -displayfd it writes no lock file).
		xvfb=$(tr -dc '0-9' < "/proc/$xpid/task/$xpid/children" 2> /dev/null)
		say "Xvfb $DISPLAY ready (-displayfd; Xvfb pid ${xvfb:-?} under timeout pid $xpid, in the sandbox)"
	fi
	exec {in}<&0
	timeout -k 10 "$tmo" dbus-run-session --config-file="$run/bus/session.conf" -- "$@" <&"$in" &
	cpid=$!
	wait "$cpid"
	rc=$?
	cpid=
	stop
	exit $rc
fi

# ---------------------------------------------------------------------------------------
# Outside: check, prepare RUN, start the sandbox.
usage() { echo "usage: hidden-display.sh [--timeout N] [--wayland] [--gpu] [--ro-bind SRC DEST]... -- COMMAND [ARG...]" >&2; exit 2; }
tmo=600 gpu=0 wayland=0 robinds=()
while [ $# -gt 0 ]; do
	case $1 in
	--timeout)
		tmo=${2:-}
		case $tmo in '' | *[!0-9]*) usage ;; esac
		[ "$tmo" -le 600 ] || { say "--timeout $tmo is over 600 s"; exit 2; }
		shift 2 ;;
	--wayland) wayland=1; shift ;;
	--gpu) gpu=1; shift ;;
	--ro-bind)
		[ $# -ge 3 ] && [ -e "$2" ] || { say "--ro-bind: no such file or directory: ${2:-}"; exit 2; }
		robinds+=(--ro-bind "$2" "$3")
		shift 3 ;;
	--) shift; break ;;
	*) usage ;;
	esac
done
[ $# -gt 0 ] || usage

command -v bwrap > /dev/null || skip "no bwrap (apt install bubblewrap)"
if [ "${HIDDEN_DISPLAY_NO_X:-}" = 1 ]; then
	:
elif [ $wayland = 1 ]; then
	command -v weston > /dev/null || skip "no weston (apt install weston)"
	[ -n "$(find /usr/lib /usr/lib64 -maxdepth 3 -name systemd-notify.so -print -quit 2> /dev/null)" ] || skip "weston has no systemd-notify module"
	command -v python3 > /dev/null || skip "no python3 (weston's ready signal)"
else
	command -v Xvfb > /dev/null || skip "no Xvfb (apt install xvfb)"
fi
command -v dbus-run-session > /dev/null || skip "no dbus-run-session (apt install dbus-daemon)"
[ $gpu = 1 ] || [ -f "$LVP" ] || skip "no lavapipe ($LVP; apt install mesa-vulkan-drivers), or use --gpu"
err=$(bwrap --unshare-net --unshare-ipc --unshare-pid --bind / / --dev /dev --proc /proc true 2>&1) ||
	skip "bwrap cannot make its namespaces here: $err"

root=$(cd "$(dirname "$self")/.." && pwd)
base=${HIDDEN_DISPLAY_DIR:-$root/.tmp/hidden-display}
mkdir -p "$base"
find "$base" -maxdepth 1 -name 'run.*' -type d -mtime +7 -exec rm -rf {} + 2> /dev/null
run=$(mktemp -d "$base/run.XXXXXX") || exit 1
mkdir -p "$run/tmp/tmp" "$run/tmp/.X11-unix" "$run/runtime" "$run/bin" "$run/bus/services"
chmod 1777 "$run/tmp" "$run/tmp/.X11-unix"
chmod 700 "$run/runtime"
if [ $wayland = 1 ]; then
	mkdir -p "$run/weston"
	# desktop-shell, as a desktop: a window has the size it asks for (kiosk-shell would make every
	# one fullscreen, so no size check could pass, WL1); no panel, lock or animations.
	printf '[core]\nmodules=systemd-notify.so\nshell=desktop-shell.so\nxwayland=false\n[shell]\npanel-position=none\nlocking=false\nanimation=none\nclose-animation=none\nstartup-animation=none\nfocus-animation=none\nbackground-color=0xff202020\n' > "$run/weston/weston.ini"
fi
: > "$run/xauthority"
: > "$run/stub-calls.log"

real_rt=${XDG_RUNTIME_DIR:-/run/user/$(id -u)}
# The private runtime directory takes the real one's path when there is one to cover.
if [ -d "$real_rt" ]; then rt=$real_rt; else rt=$run/runtime; fi

# The stubs: a call is logged, nothing is opened, notified or chosen.
stubs="xdg-open xdg-email x-www-browser sensible-browser www-browser browser notify-send zenity kdialog gio"
binds=() apparmor=
for s in $stubs; do
	printf '#!/bin/sh\n# hidden-display stub: log the call, do nothing\nprintf "%%s\\t%%s\\n" %s "$*" >> %q\nexit 1\n' "$s" "$run/stub-calls.log" > "$run/bin/$s"
	chmod +x "$run/bin/$s"
	for d in /usr/local/bin /usr/bin /usr/sbin /usr/games; do
		# Only a regular file of that name: x-www-browser's symlink chain ends at a
		# browser, whose own name stays reachable (it is not one of the stubs' names).
		# Not a file with an AppArmor profile attached by its path (notify-send on Ubuntu):
		# the stub would run under that profile, which lets it neither start /bin/sh nor
		# write the log (it crashes). The real one stays there for `env -i` callers; it
		# reaches only the private bus, which has no notification service.
		[ -f "$d/$s" ] && [ ! -L "$d/$s" ] || continue
		if grep -qsE "^[[:space:]]*profile[[:space:]]+[^[:space:]]+[[:space:]]+$d/$s([[:space:]]|\{|\$)" /etc/apparmor.d/*; then
			apparmor="$apparmor $d/$s"
			continue
		fi
		binds+=(--ro-bind "$run/bin/$s" "$d/$s")
	done
done

# The private session bus: only the AT-SPI bus launcher can be activated on it.
launcher=
for p in /usr/libexec/at-spi-bus-launcher /usr/lib/at-spi2-core/at-spi-bus-launcher /usr/lib/at-spi-bus-launcher; do
	[ -x "$p" ] && { launcher=$p; break; }
done
[ -z "$launcher" ] || printf '[D-BUS Service]\nName=org.a11y.Bus\nExec=%s\n' "$launcher" > "$run/bus/services/org.a11y.Bus.service"
cat > "$run/bus/session.conf" << EOF
<!DOCTYPE busconfig PUBLIC "-//freedesktop//DTD D-Bus Bus Configuration 1.0//EN"
 "http://www.freedesktop.org/standards/dbus/1.0/busconfig.dtd">
<busconfig>
  <type>session</type>
  <keep_umask/>
  <listen>unix:dir=$rt</listen>
  <auth>EXTERNAL</auth>
  <servicedir>$run/bus/services</servicedir>
  <policy context="default">
    <allow send_destination="*" eavesdrop="true"/>
    <allow eavesdrop="true"/>
    <allow own="*"/>
  </policy>
</busconfig>
EOF

# The display number: the first from 10 up that the host does not use (no socket, lock or
# abstract socket), so that even a client that escaped the sandbox's network namespace
# would find no X server at DISPLAY, never the user's (whose Xwayland is :0 and :1).
dn=10
while [ -e "/tmp/.X11-unix/X$dn" ] || [ -e "/tmp/.X$dn-lock" ] || grep -qs " @/tmp/.X11-unix/X$dn\$" /proc/net/unix; do dn=$((dn + 1)); done

if [ $gpu = 1 ]; then
	say "Vulkan: the system's drivers (--gpu; /dev passed through; Xvfb has no DRI3, so a hardware driver may fail to present)"
	dev=(--dev-bind /dev /dev)
else
	say "Vulkan: lavapipe (software; VK_DRIVER_FILES=$LVP; no /dev/dri in the sandbox)"
	dev=(--dev /dev)
fi
[ -z "$apparmor" ] || say "not covered by a stub (AppArmor profile; PATH callers still get the stub):$apparmor"
say "sandbox $run (/tmp, $rt private; network: lo only)"
args=(--die-with-parent --unshare-net --unshare-ipc --unshare-pid --as-pid-1
	--bind / / "${dev[@]}" --proc /proc
	--bind "$run/tmp" /tmp --bind "$run/runtime" "$rt")
[ -d /run/dbus ] && args+=(--tmpfs /run/dbus)
args+=("${binds[@]}" "${robinds[@]}" --chdir "$PWD" --info-fd 3)

bpid=
fwd() { # forward a signal to the sandbox's PID 1 (this script's inner half), else to bwrap
	local c
	c=$(sed -n 's/.*"child-pid": *\([0-9]*\).*/\1/p' "$run/bwrap-info.json" 2> /dev/null)
	kill -TERM "${c:-$bpid}" 2> /dev/null
}
trap fwd HUP INT TERM
HD_RUN=$run HD_DISPLAY=$dn HD_TIMEOUT=$tmo HD_GPU=$gpu HD_WAYLAND=$wayland HD_RT=$rt HD_REAL_RT=$real_rt \
	bwrap "${args[@]}" -- bash "$self" --inner -- "$@" 3> "$run/bwrap-info.json" <&0 &
bpid=$!
wait "$bpid"
rc=$?
# A forwarded signal interrupts the wait: wait again for the sandbox to end.
while kill -0 "$bpid" 2> /dev/null; do wait "$bpid"; rc=$?; done

if [ -s "$run/stub-calls.log" ]; then
	say "stub calls (nothing was opened, notified or chosen):"
	sed 's/^/hidden-display:   /' "$run/stub-calls.log" >&2
else
	say "no open, notify or chooser calls"
fi
[ "${HIDDEN_DISPLAY_KEEP:-}" = 1 ] || rm -rf "$run/tmp" "$run/runtime"
exit $rc
