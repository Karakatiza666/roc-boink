#!/usr/bin/env bash
# The tests of `.rocl` files (docs/ROCL.md): packages/rocl, programs/rocl and plugins/rocl.
# Usage: tests/rocl/run.sh PART ROC [ZIG ARGS...]
#
# | PART | Runs | Needs |
# | --- | --- | --- |
# | read | check.py and mutants.py: the reader on its examples, and its mutants | |
# | tool | the bundles of the program `rocl`: `roc install` and a run | network, for basic-cli |
# | web | shelf.mjs: `boink dev` on shelf/ in headless Chromium. No Playwright: nothing runs | zig build host boink plugin-host |
# | dvui | shelf.scm: shelf/ on DVUI with no window | ZIG |
set -euo pipefail
cd "$(dirname "$0")/../.."
[ $# -ge 2 ] || { echo "usage: tests/rocl/run.sh read|tool|web|dvui ROC [ZIG ARGS...]" >&2; exit 2; }
part=$1 roc=$2
shift 2
case $part in
read)
	python3 -I tests/rocl/check.py "$roc"
	python3 -I tests/rocl/mutants.py "$roc"
	;;
tool) scripts/release-rocl.sh check "$roc" ;;
web)
	export PW=$PWD/tools/playwright/node_modules/playwright/index.mjs PLAYWRIGHT_BROWSERS_PATH=$PWD/tools/ms-playwright
	[ -f "$PW" ] || { echo "rocl web: skipped (not passed): no Playwright (scripts/fetch-tools.sh)"; exit 0; }
	node=tools/node/bin/node
	[ -x "$node" ] || node=node
	"$node" tests/rocl/shelf.mjs zig-out/bin/boink "$roc"
	;;
dvui)
	[ $# -ge 1 ] || { echo "rocl dvui: no ZIG" >&2; exit 2; }
	SPECS=tests/rocl/shelf.scm "$@" spec-dvui
	;;
*) echo "rocl: no part $part" >&2; exit 2 ;;
esac
