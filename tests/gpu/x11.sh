#!/usr/bin/env bash
# gpu-present-x11: run a test program under an Xvfb that this script starts and stops (xvfb-run
# needs xauth). Usage: x11.sh PROGRAM [ARGS...]. The ICD: VK_ICD_FILENAMES.
set -uo pipefail
command -v Xvfb > /dev/null || { echo "[gpu-present-x11] Xvfb is not installed"; exit 1; }
n=90
while [ -e "/tmp/.X11-unix/X$n" ] || [ -e "/tmp/.X$n-lock" ]; do n=$((n + 1)); done
Xvfb ":$n" -screen 0 640x480x24 -nolisten tcp > /dev/null 2>&1 &
xvfb=$!
trap 'kill "$xvfb" 2> /dev/null; wait "$xvfb" 2> /dev/null' EXIT
for _ in $(seq 50); do [ -e "/tmp/.X11-unix/X$n" ] && break; sleep 0.1; done
[ -e "/tmp/.X11-unix/X$n" ] || { echo "[gpu-present-x11] Xvfb :$n did not start"; exit 1; }
unset WAYLAND_DISPLAY WAYLAND_SOCKET XDG_SESSION_TYPE
export DISPLAY=":$n"
# The lavapipe of the Android emulator has its own libxcb, which breaks the X connection.
if [[ "${VK_ICD_FILENAMES:-}" == *android-sdk* ]]; then
  LD_PRELOAD=$(ls /lib/x86_64-linux-gnu/libxcb*.so.? | tr '\n' ':')
  export LD_PRELOAD
fi
timeout 300 "$@"
