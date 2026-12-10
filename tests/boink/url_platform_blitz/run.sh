#!/usr/bin/env bash
# An app on roc-boink-blitz by URL gets Blitz templates: <boink:port> and <boink:url> are the
# errors of tests/boink/err_target_blitz, as with platforms/blitz/main.roc.
# Usage: run.sh <boink> <roc> <work dir>
set -u
boink=$1 roc=$2 work=$3
. "$(dirname "$0")/../url_platform.sh"
rm -rf "$work"; mkdir -p "$work"
emits "$work/port" "$(bundle_url blitz)" "$tests/err_target_blitz/Port.boink" "$tests/err_target_blitz/port.txt"
emits "$work/url" "$(bundle_url blitz)" "$tests/err_target_blitz/Url.boink" "$tests/err_target_blitz/url.txt"
exit $fail
