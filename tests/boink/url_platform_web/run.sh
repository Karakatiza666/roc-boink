#!/usr/bin/env bash
# An app on the web bundle by URL (roc-boink-web, the platform of header.roc) gets HTML
# templates: <boink:port> compiles (Blitz refuses it, url_platform_blitz). The 0.0.1 web
# bundles (web-check, web-templates, web-templates-check) name no platform (url_platform_none).
# Usage: run.sh <boink> <roc> <work dir>
set -u
boink=$1 roc=$2 work=$3
. "$(dirname "$0")/../url_platform.sh"
rm -rf "$work"; mkdir -p "$work"
for n in web; do
	emits "$work/$n" "$(bundle_url $n)" "$tests/err_target_blitz/Port.boink" -
done
exit $fail
