#!/usr/bin/env bash
# Spike S3 (docs/design/gpu-worker-design.md 10.4): the surface probe on each backend of this OS.
# Usage: run.sh [PROBE]  (default: the probe beside this script)
# Linux: under an Xvfb that this script starts and stops; the session's display is never used.
# Windows (Git Bash): D3D12, then WARP. macOS: Metal.
# A case line is "ok NAME: LINE" or "bad NAME: LINE"; the last line counts them.
set -uo pipefail
dir=$(cd "$(dirname "$0")" && pwd)
probe=${1:-$dir/gpu-surface-probe}
cases=0
bad=0
limit=()
if command -v timeout > /dev/null; then limit=(timeout 60); fi

# case NAME ALLOWED FLAGS...  ALLOWED: ERE that one output line must match, with exit 0 for PASS
# and 2 for ERROR. "KNOWN text" also allows the abort of wgpu-native that prints that text.
run_case() {
  local name=$1 allowed=$2 out code line known=
  shift 2
  if [[ $allowed == *"|KNOWN "* ]]; then known=${allowed#*|KNOWN }; allowed=${allowed%%|KNOWN *}; fi
  out=$(${limit[@]+"${limit[@]}"} "$probe" "$@" 2>&1)
  code=$?
  cases=$((cases + 1))
  line=$(grep -E "^(PASS|FAIL|ERROR) " <<< "$out" | tail -1)
  if [[ "$code $line" == "0 PASS "* || "$code $line" == "2 ERROR "* ]] && grep -qE "^($allowed)" <<< "$line"; then
    echo "ok $name: $line"
    [[ $line == PASS* ]] || sed -n '/^ERROR /,$p' <<< "$out" | sed 's/^/    /'
  elif [ -n "$known" ] && [ "$code" != 0 ] && grep -qF "$known" <<< "$out"; then
    echo "ok $name: KNOWN abort (exit $code): $known"
  else
    bad=$((bad + 1))
    echo "bad $name (exit $code):"
    sed 's/^/    /' <<< "$out"
  fi
}

case $(uname -s) in
  Linux)
    command -v Xvfb > /dev/null || { echo "[gpu-surface] Xvfb is not installed"; exit 1; }
    n=90
    while [ -e "/tmp/.X11-unix/X$n" ] || [ -e "/tmp/.X$n-lock" ]; do n=$((n + 1)); done
    Xvfb ":$n" -screen 0 800x600x24 -nolisten tcp > /dev/null 2>&1 &
    xvfb=$!
    trap 'kill "$xvfb" 2> /dev/null; wait "$xvfb" 2> /dev/null' EXIT
    for _ in $(seq 50); do [ -e "/tmp/.X11-unix/X$n" ] && break; sleep 0.1; done
    [ -e "/tmp/.X11-unix/X$n" ] || { echo "[gpu-surface] Xvfb :$n did not start"; exit 1; }
    echo "[gpu-surface] Xvfb :$n (pid $xvfb)"
    unset WAYLAND_DISPLAY WAYLAND_SOCKET XDG_SESSION_TYPE SDL_VIDEODRIVER
    export DISPLAY=":$n" SDL_VIDEO_DRIVER=x11
    xlib='Vulkan driver does not support VK_KHR_xlib_surface'
    run_case 'x11 vulkan xcb' 'PASS' --backend=vulkan --native=xcb
    run_case 'x11 vulkan xlib' "PASS|KNOWN $xlib" --backend=vulkan
    run_case 'x11 gl xlib, display handle' 'PASS' --backend=gl --display-handle
    run_case 'x11 gl xlib' 'PASS|ERROR' --backend=gl
    run_case 'x11 gl xcb' 'PASS|ERROR' --backend=gl --native=xcb
    run_case 'x11 gl xcb, display handle' 'PASS|KNOWN not yet implemented: xcb' --backend=gl --native=xcb --display-handle
    run_case 'x11 vulkan, gpu.zig' "PASS|KNOWN $xlib" --backend=vulkan --via-gpu
    run_case 'x11 gl, gpu.zig' 'PASS|KNOWN Surface is not configured for presentation' --backend=gl --via-gpu
    VK_ICD_FILENAMES=/nonexistent VK_DRIVER_FILES=/nonexistent run_case 'x11 vulkan, no driver' 'ERROR' --backend=vulkan
    echo "[gpu-surface] SKIP wayland: not tested here (no headless compositor in this script)"
    ;;
  Darwin)
    run_case 'cocoa metal' 'PASS' --backend=metal
    run_case 'cocoa metal, gpu.zig' 'PASS' --backend=metal --via-gpu
    ;;
  MINGW* | MSYS* | CYGWIN*)
    [ -e "$probe" ] || probe=$probe.exe
    run_case 'win32 d3d12' 'PASS' --backend=dx12
    run_case 'win32 d3d12 WARP' 'PASS' --backend=warp
    run_case 'win32 d3d12, gpu.zig' 'PASS' --backend=dx12 --via-gpu
    ;;
  *)
    echo "[gpu-surface] unknown system $(uname -s)"
    exit 1
    ;;
esac
echo "[gpu-surface] $cases cases, $bad failed"
[ "$bad" = 0 ]
