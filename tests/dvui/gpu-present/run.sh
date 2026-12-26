#!/usr/bin/env bash
# Spike DVP0: the cases of the present spike, each under one Xvfb that this script starts and stops.
# Usage: run.sh PROBE [CASE FLAGS...]  (no flags: every case). The ICD: VK_ICD_FILENAMES.
# SwiftShader offers no Mailbox: that case fails there.
set -uo pipefail
probe=$1
shift
command -v Xvfb > /dev/null || { echo "[dvp-spike] Xvfb is not installed"; exit 1; }
n=90
while [ -e "/tmp/.X11-unix/X$n" ] || [ -e "/tmp/.X$n-lock" ]; do n=$((n + 1)); done
Xvfb ":$n" -screen 0 1600x900x24 -nolisten tcp > /dev/null 2>&1 &
xvfb=$!
trap 'kill -CONT "$xvfb" 2> /dev/null; kill "$xvfb" 2> /dev/null; wait "$xvfb" 2> /dev/null' EXIT
for _ in $(seq 50); do [ -e "/tmp/.X11-unix/X$n" ] && break; sleep 0.1; done
[ -e "/tmp/.X11-unix/X$n" ] || { echo "[dvp-spike] Xvfb :$n did not start"; exit 1; }
unset WAYLAND_DISPLAY WAYLAND_SOCKET XDG_SESSION_TYPE SDL_VIDEODRIVER
export DISPLAY=":$n" SDL_VIDEO_DRIVER=x11 SPIKE_STALL_PID=$xvfb
# The lavapipe of the Android emulator has its own copy of libxcb, which breaks SDL's connection
# (X error BadRequest): the system's libxcb comes first then.
if [[ "${VK_ICD_FILENAMES:-}" == *android-sdk* ]]; then
  preload=$(ls /lib/x86_64-linux-gnu/libxcb*.so.? | tr '\n' ':')
  export LD_PRELOAD=$preload
fi
bad=0
run() {
  echo "== $*"
  timeout 400 "$probe" "$@"
  code=$?
  [ $code = 0 ] || { echo "exit $code"; bad=1; }
}
if [ $# -gt 0 ]; then
  run "$@"
else
  run --windows=1 --frames=600
  run --windows=2 --frames=600
  run --windows=1 --frames=10000 --work=50 --g-busy=1000
  run --windows=2 --frames=600 --g-busy=2000
  run --windows=2 --frames=600 --present=mailbox
  run --windows=1 --frames=300 --reconfigure-every=30 --g-busy=2000
  run --windows=1 --frames=600 --offscreen
  run --windows=2 --frames=600 --offscreen --g-busy=2000
  run --windows=2 --frames=600 --slots=1
  run --windows=1 --frames=600 --slots=1
  run --windows=1 --frames=600 --gate
  run --windows=2 --frames=600 --gate
  run --windows=1 --frames=300 --slots=1 --ui-ms=4
  run --windows=1 --frames=300 --gate --ui-ms=4
  run --windows=1 --frames=100 --g-delay-ms=20
  run --windows=1 --frames=100 --g-delay-ms=20 --no-wait
  run --windows=2 --frames=120 --hide-at=60
  run --windows=1 --frames=120 --stall-at=60 --g-busy=2000
  run --windows=1 --frames=20 --scopes
fi
exit $bad
