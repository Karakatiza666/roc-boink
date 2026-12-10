#!/usr/bin/env bash
# An app on roc-boink-dvui-platform by URL gets DVUI templates (roc-boink-dvui is the
# package: url_platform_none): the output of tests/boink/target_dvui.
# Usage: run.sh <boink> <roc> <work dir>
set -u
boink=$1 roc=$2 work=$3
. "$(dirname "$0")/../url_platform.sh"
rm -rf "$work"; mkdir -p "$work"
same_gen "$work/a" "$(bundle_url dvui-platform)" "$tests/target_dvui/Form.boink" "$tests/target_dvui"
exit $fail
