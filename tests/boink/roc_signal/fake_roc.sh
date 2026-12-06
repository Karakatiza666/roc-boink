#!/usr/bin/env bash
# A stand-in for roc in tests/boink/roc_signal: roc `$FAKE_ROC_DIE` kills itself with
# SIGKILL; any other subcommand exits 0.
[ "$1" = "$FAKE_ROC_DIE" ] && kill -KILL $$
exit 0
