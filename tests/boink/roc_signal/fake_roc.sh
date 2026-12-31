#!/usr/bin/env bash
# A stand-in for roc in tests/boink/roc_signal: roc `$FAKE_ROC_DIE` kills itself with
# SIGKILL; any other subcommand is good. FAKE_ROC_STOP is an exit code: `roc check` and `roc build` end with
# it before their last line, after the text $FAKE_ROC_SAYS, and `build` makes its output.
[ "$1" = "$FAKE_ROC_DIE" ] && kill -KILL $$
if [ -n "${FAKE_ROC_STOP:-}" ]; then
	for x in "$@"; do case $x in --output=*) echo part >"${x#--output=}" ;; esac; done
	[ -z "$FAKE_ROC_SAYS" ] || printf '%s\n' "$FAKE_ROC_SAYS" >&2
	exit "$FAKE_ROC_STOP"
fi
echo "No errors found in 1ms for app.roc"
