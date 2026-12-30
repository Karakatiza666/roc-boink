#!/usr/bin/env bash
# `boink build` of a web app that uses a service the web does not have (zig/boink/src/grants.zig):
# the build fails with the reason, both for a site and for `--output` alone.
# Usage: run.sh <boink> <roc> <work dir> (the work dir is as deep as this directory, so the
# relative paths of the app's header hold)
set -u
boink=$1 roc=$2 work=$3
here=$(cd "$(dirname "$0")" && pwd)
fail=0
rm -rf "$work"; mkdir -p "$(dirname "$work")"; cp -r "$here" "$work"
cd "$work" || exit 1

want="boink: the app uses Process, which the web platform does not have"
for output in "" "--output=app.wasm --target=wasm32 --wasm-stack-size=1048576 --opt=size"; do
	# shellcheck disable=SC2086
	got=$(timeout 600 "$boink" build --roc="$roc" $output app.roc 2>&1); status=$?
	[ $status -eq 1 ] || { echo "FAIL web_services: exit $status, want 1 ($output): $got"; fail=1; }
	case $got in *"$want"*) ;; *) echo "FAIL web_services: no refusal ($output): $got"; fail=1 ;; esac
done
[ ! -e dist ] || { echo "FAIL web_services: a site was written"; fail=1; }
exit $fail
