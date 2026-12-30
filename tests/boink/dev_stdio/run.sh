#!/usr/bin/env bash
# `boink dev --stdio`, for an editor that starts it: the messages are on standard output, and the end of
# standard input ends boink and all that it started (stdio.py).
# Usage: run.sh <boink> <roc> <work dir> (scripts/boink-test.sh runs it from the repo root).
set -u
boink=$1 work=$3
here=$(cd "$(dirname "$0")" && pwd)
rm -rf "$work"
mkdir -p "$work/app"
printf 'app [main] { pf: platform "x.roc" }\n\nmain = 1\n' >"$work/app/app.roc"
printf '#!/bin/sh\necho "a build error"\nexit 1\n' >"$work/fails"
printf '#!/bin/sh\necho x >>"%s/started"\nsleep 60\n' "$work" >"$work/sleeps"
printf '#!/bin/sh\necho "roc sees $(cat "%s/app/B.roc")"\necho x >>"%s/app/log.txt"\nsleep 1\nexit 1\n' "$work" "$work" >"$work/slow"
echo one >"$work/app/B.roc"
chmod +x "$work/fails" "$work/sleeps" "$work/slow"
exec python3 -I "$here/stdio.py" "$boink" "$work"
