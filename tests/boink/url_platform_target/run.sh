#!/usr/bin/env bash
# --target= wins over the platform URL.
# Usage: run.sh <boink> <roc> <work dir>
set -u
boink=$1 roc=$2 work=$3
. "$(dirname "$0")/../url_platform.sh"
rm -rf "$work"; mkdir -p "$work"
emits "$work/a" "$(bundle_url blitz)" "$tests/err_target_blitz/Port.boink" - --target=html
emits "$work/b" "$(bundle_url web)" "$tests/err_target_blitz/Port.boink" "$tests/err_target_blitz/port.txt" --target=blitz
same_gen "$work/c" "$(bundle_url macos)" "$tests/target_dvui/Form.boink" "$tests/target_dvui" --target=dvui
exit $fail
