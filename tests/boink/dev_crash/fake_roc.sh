#!/usr/bin/env bash
# A stand-in for roc in tests/boink/dev_crash. Each call appends its subcommand to
# $FAKE_ROC_LOG. FAKE_ROC_MODE: `crash` (build dies by SIGSEGV, check gives a canned
# report), `both` (build and check die by SIGSEGV), `error` (build exits 1 with a report).
echo "$1" >>"$FAKE_ROC_LOG"
case "$FAKE_ROC_MODE:$1" in
handler:build)
	echo 'Segmentation fault (SIGSEGV) in the Roc compiler.'
	exit 139 ;;
crash:check | handler:check)
	echo '── ✗ canned check error ─── app.roc:3:7'
	echo 'Found 1 error and 0 warnings in 1 ms'
	exit 1 ;;
error:build)
	echo '── ✗ plain build error ─── app.roc:3:7'
	echo 'Found 1 error and 0 warnings in 1 ms'
	exit 1 ;;
*) kill -SEGV $$ ;;
esac
