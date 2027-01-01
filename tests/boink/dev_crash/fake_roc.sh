#!/usr/bin/env bash
# A stand-in for roc in tests/boink/dev_crash. Each call appends its subcommand and
# its options for a repeat to $FAKE_ROC_LOG. FAKE_ROC_MODE: `crash` (build dies by SIGSEGV, check gives a canned
# report), `jobs` (build dies by SIGSEGV but with one job), `both` (build and check die by SIGSEGV), `error` (build exits 1 with a report),
# `silent` (build writes its output and exits 0 with no text).
call=$1
for x in "$@"; do case $x in --no-cache | --jobs=1) call="$call $x" ;; esac; done
echo "$call" >>"$FAKE_ROC_LOG"
case "$FAKE_ROC_MODE:$1" in
handler:build)
	echo 'Segmentation fault (SIGSEGV) in the Roc compiler.'
	printf '\nWork in progress on thread 1 (main), outermost first:\n  post-check    monotype %s\n' "$PWD/app.roc"
	exit 139 ;;
crash:check | handler:check)
	echo '── ✗ canned check error ─── app.roc:3:7'
	echo 'Found 1 error and 0 warnings in 1 ms'
	exit 1 ;;
jobs:build)
	case $call in *--jobs=1*) echo '0 errors and 0 warnings' ;; *) kill -SEGV $$ ;; esac ;;
error:build)
	echo '── ✗ plain build error ─── app.roc:3:7'
	echo 'Found 1 error and 0 warnings in 1 ms'
	exit 1 ;;
silent:build)
	for x in "$@"; do case $x in --output=*) echo part >"${x#--output=}" ;; esac; done ;;
*) kill -SEGV $$ ;;
esac
