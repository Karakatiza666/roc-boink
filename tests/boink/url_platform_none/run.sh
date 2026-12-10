#!/usr/bin/env bash
# A URL that names no platform keeps today's behaviour (HTML templates: <boink:port>
# compiles): the packages (core, html, html-widgets, appkit, dvui, plugin-api), the 0.0.1
# web bundles (web-check, web-templates, web-templates-check), the plugin
# platform (a Build.roc names it, never an app), an unknown name, a bundle without a hash,
# a URL of another host and boink's tool archive.
# Usage: run.sh <boink> <roc> <work dir>
set -u
boink=$1 roc=$2 work=$3
. "$(dirname "$0")/../url_platform.sh"
rm -rf "$work"; mkdir -p "$work"
i=0
for url in "$(bundle_url core)" "$(bundle_url html)" "$(bundle_url html-widgets)" "$(bundle_url appkit)" \
	"$(bundle_url dvui)" "$(bundle_url web-check)" "$(bundle_url web-templates)" \
	"$(bundle_url web-templates-check)" "$(bundle_url plugin-api)" "$(bundle_url plugin)" "$(bundle_url frobnicate)" \
	"$base/roc-boink-blitz.tar.zst" "https://example.com/blitz/$hash.tar.zst" \
	"$base/boink-0.0.2-x64glibc.tar.gz"; do
	i=$((i + 1))
	emits "$work/$i" "$url" "$tests/err_target_blitz/Port.boink" -
done
exit $fail
