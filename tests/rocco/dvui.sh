#!/usr/bin/env bash
# The specs of the adapter on the DVUI spec driver: tests/rocco/phys (the forking physics service
# RoccoWorker.phys with pools of 4 and 1 lanes). Needs scripts/fetch-rocconstein.sh first.
# Usage: tests/rocco/dvui.sh ZIG [ZIG ARGS...] (the zig command of `zig build`).
set -euo pipefail
root=$(cd "$(dirname "$0")/../.." && pwd)
cd "$root"
[ $# -ge 1 ] || { echo "usage: tests/rocco/dvui.sh ZIG [ZIG ARGS...]" >&2; exit 2; }
SPECS="tests/rocco/phys/phys_fork.scm tests/rocco/phys/phys_fork_one.scm" "$@" spec-dvui
