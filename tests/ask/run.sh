#!/usr/bin/env bash
# `boink ask` to a running game, on each host that this machine has: tests/ask/run.sh ROC [HOST...]
# PORT: the port of `web`. It needs `zig build host boink`.
#
# | Host | Needs |
# | --- | --- |
# | web | Playwright. GPU=hw: the graphics card |
# | blitz | scripts/blitz.sh host, libxkbcommon-x11, Xvfb, a Vulkan driver such as lavapipe |
# | dvui | Xvfb, a Vulkan driver, and a platform with the GPU host in zig-out/dvui-ask-platform |
#
# `boink dev` makes no GPU host in a checkout, so make that platform by hand:
#   scripts/package-dvui.sh dev-platform && zig build dvui-release -Ddvui -Dgpu
#   cp -R zig-out/dvui-dev-platform zig-out/dvui-ask-platform
#   scripts/package-dvui.sh platform zig-out/dvui-ask-platform gpu ../../packages/core/main.roc x64glibc
# A phone: node tests/ask/ask.mjs BOINK ROC android SERIAL.
set -euo pipefail
cd "$(dirname "$0")/../.."
[ $# -ge 1 ] || { echo "usage: tests/ask/run.sh ROC [web|blitz|dvui ...]" >&2; exit 2; }
roc=$1
shift
[ $# -gt 0 ] || set -- web blitz dvui
export PW=${PW:-$PWD/tools/playwright/node_modules/playwright/index.mjs} PLAYWRIGHT_BROWSERS_PATH=${PLAYWRIGHT_BROWSERS_PATH:-$PWD/tools/ms-playwright}
node=tools/node/bin/node
[ -x "$node" ] || node=node
for host in "$@"; do
  why=
  case $host in
    web) [ -f "$PW" ] || why="no Playwright (scripts/fetch-tools.sh)" ;;
    *) command -v Xvfb > /dev/null || why="no Xvfb" ;;
  esac
  if [ "$host" = blitz ] && [ ! -f platforms/blitz/targets/x64glibc/libhost.a ]; then why="no host of scripts/blitz.sh host"; fi
  if [ "$host" = blitz ] && ! python3 -I -c 'import ctypes; ctypes.CDLL("libxkbcommon-x11.so")' 2> /dev/null; then why="no libxkbcommon-x11.so"; fi
  if [ "$host" = dvui ] && [ ! -f zig-out/dvui-ask-platform/gpu.roc ]; then why="no zig-out/dvui-ask-platform"; fi
  if [ -n "$why" ]; then echo "ask $host: skipped (not passed): $why"; continue; fi
  "$node" tests/ask/ask.mjs "${BOINK:-zig-out/bin/boink}" "$roc" "$host" ${PORT:+"$PORT"}
done
