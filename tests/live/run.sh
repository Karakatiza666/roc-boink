#!/usr/bin/env bash
# A running app under `boink dev` takes a changed value of a plugin (`plugin.Value`, packages/devmode) with no build.
# Usage: tests/live/run.sh ROC web|blitz|dvui
#
# | Part | Needs `zig build host boink plugin-host`, and |
# | --- | --- |
# | web | Playwright (scripts/fetch-tools.sh) |
# | blitz | scripts/blitz.sh host |
# | dvui | zig build -Dgpu dvui-spec-host |
#
# The first part also runs the tests of the plugin.
set -euo pipefail
cd "$(dirname "$0")/../.."
[ $# = 2 ] || { echo "usage: tests/live/run.sh ROC web|blitz|dvui" >&2; exit 2; }
roc=$1 host=$2
node=tools/node/bin/node
[ -x "$node" ] || node=node
case $host in
web)
	export PW=$PWD/tools/playwright/node_modules/playwright/index.mjs PLAYWRIGHT_BROWSERS_PATH=$PWD/tools/ms-playwright
	[ -f "$PW" ] || { echo "live web: no Playwright (scripts/fetch-tools.sh)" >&2; exit 1; }
	bash scripts/roc-ok.sh "$roc" test tests/live/mood/plugin/main.roc
	;;
blitz) [ -f platforms/blitz/targets/x64glibc/libhost.a ] || { echo "live blitz: no host of scripts/blitz.sh host" >&2; exit 1; } ;;
dvui) [ -f zig-out/dvui-spec-host/host.o ] || { echo "live dvui: no zig-out/dvui-spec-host" >&2; exit 1; } ;;
*) echo "live: no part $host" >&2; exit 2 ;;
esac
"$node" tests/live/mood.mjs zig-out/bin/boink "$roc" "$host"
