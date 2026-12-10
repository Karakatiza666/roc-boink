#!/usr/bin/env bash
# An app on roc-boink-macos by URL:
#   1. gets macOS templates: the output of tests/boink/target_macos;
#   2. with no .boink file in its directory and no `ops`, boink check refuses it before roc
#      runs, with the message of tests/boink/macos_no_ops (macosNoOps looks at the app's
#      directory, not the platform's), with an empty Roc cache and nothing fetched: the
#      check comes before the stage's `roc deps` (stage.zig `pick`); ROC is a script that
#      logs every call, and the cache and the app's .boink/platform-deps.roc stay absent.
# Usage: run.sh <boink> <roc> <work dir>
set -u
boink=$1 roc=$2 work=$3
. "$(dirname "$0")/../url_platform.sh"
rm -rf "$work"; mkdir -p "$work"
same_gen "$work/a" "$(bundle_url macos)" "$tests/target_macos/Gallery.boink" "$tests/target_macos"
root=$(cd "$tests/../.." && pwd)
mkdir -p "$work/b"
sed -e "s#platform \"[^\"]*\"#platform \"$(bundle_url macos)\"#" -e "s#\"\.\./\.\./\.\./#\"$root/#" "$tests/macos_no_ops/app.roc" > "$work/b/app.roc"
printf '#!/bin/sh\necho "$*" >> "%s"\nexit 1\n' "$work/roc.log" > "$work/roc"
chmod +x "$work/roc"
got=$(cd "$work/b" && env -i PATH=/usr/bin:/bin HOME="$work/home" XDG_CACHE_HOME="$work/cache" timeout 20 "$boink" check --roc="$work/roc" app.roc 2>&1); status=$?
if [ -e "$work/roc.log" ] || [ -e "$work/cache" ] || [ -e "$work/home" ] || [ -e "$work/b/.boink/platform-deps.roc" ]; then
	echo "FAIL macOS URL app without a template: roc ran or a cache was made:"; cat "$work/roc.log" 2>/dev/null; fail=1
fi
if [ $status -eq 1 ] && diff -u "$tests/macos_no_ops/messages.txt" <(printf '%s\n' "$got"); then
	echo "ok   macOS URL app without a template: NO TEMPLATE, nothing fetched"
else
	echo "FAIL macOS URL app without a template: exit $status, want 1 and macos_no_ops/messages.txt"; printf '%s\n' "$got" | head -12; fail=1
fi
exit $fail
