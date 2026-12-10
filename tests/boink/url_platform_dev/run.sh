#!/usr/bin/env bash
# `boink dev` of an app on roc-boink-blitz by URL picks the Blitz host (flavor.zig
# `appPlatform`, dev.zig), as an app on platforms/blitz/main.roc does. Only the selection:
# --no-host-build, a fake roc that builds nothing and NODE that cannot run, so neither host
# is built and no server starts; at most 5 s.
# Usage: run.sh <boink> <roc> <work dir>
set -u
boink=$1 roc=$2 work=$3
. "$(dirname "$0")/../url_platform.sh"
rm -rf "$work"; mkdir -p "$work"
url_app "$work/a" "$(bundle_url blitz)"
printf '#!/bin/sh\nexit 1\n' > "$work/roc"
chmod +x "$work/roc"
got=$(cd "$work/a" && ROC="$work/roc" NODE=/nonexistent/node XDG_CACHE_HOME="$work/cache" timeout 20 \
	"$boink" dev --no-host-build --max-builds=1 --max-seconds=5 app.roc 2>&1)
if printf '%s\n' "$got" | grep -q '^boink dev: blitz, level'; then
	echo "ok   boink dev of a Blitz URL app: the Blitz host"
else
	echo "FAIL boink dev of a Blitz URL app: not the Blitz host:"; printf '%s\n' "$got" | head -12; fail=1
fi
exit $fail
