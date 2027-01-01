#!/usr/bin/env bash
# The tests of `.rocl` files that need more than `roc test` (which `zig build test-roc` runs).
# Usage: tests/rocl/run.sh PART ROC [ZIG [ZIG ARGS...]]
#
# | PART | Test | Needs |
# | --- | --- | --- |
# | read | check.py and mutants.py: the reader on the author document, and its mutants | |
# | tool | program.py: the program `rocl` on files, with the compiler, and the rows of levels. Then its bundles: `roc install` and a run | network, for basic-cli |
# | plugin | plugin.py: faults at their places in `boink check` and `boink lsp`, the arena of prophunt3d | zig build boink plugin-host |
# | web | yard.mjs: `boink dev` on yard/ in headless Chromium. No Playwright: nothing runs | zig build host boink plugin-host |
# | dvui | yard.scm: yard/ on DVUI with SwiftShader and no window | ZIG |
#
# All but `read` need the checkout of scripts/fetch-rocconstein.sh.
set -euo pipefail
cd "$(dirname "$0")/../.."
[ $# -ge 2 ] || { echo "usage: tests/rocl/run.sh read|tool|plugin|web|dvui ROC [ZIG ARGS...]" >&2; exit 2; }
part=$1 roc=$2
shift 2
case $part in
read)
	python3 -I tests/rocl/check.py "$roc"
	python3 -I tests/rocl/mutants.py "$roc"
	;;
tool)
	python3 -I tests/rocl/program.py "$roc" .tmp/rocconstein
	scripts/release-rocl.sh check "$roc"
	;;
plugin) python3 -I tests/rocl/plugin.py zig-out/bin/boink "$roc" .tmp/rocconstein ;;
web)
	export PW=$PWD/tools/playwright/node_modules/playwright/index.mjs PLAYWRIGHT_BROWSERS_PATH=$PWD/tools/ms-playwright
	[ -f "$PW" ] || { echo "rocl web: skipped (not passed): no Playwright (scripts/fetch-tools.sh)"; exit 0; }
	node=tools/node/bin/node
	[ -x "$node" ] || node=node
	"$node" tests/rocl/yard.mjs zig-out/bin/boink "$roc"
	;;
dvui)
	[ $# -ge 1 ] || { echo "rocl dvui: no ZIG" >&2; exit 2; }
	SPECS=tests/rocl/yard.scm "$@" -Dgpu spec-dvui-gpu
	;;
*) echo "rocl: no part $part" >&2; exit 2 ;;
esac
