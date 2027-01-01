#!/usr/bin/env bash
# The limits of memory and time of roc, and the end of all that boink started: limits.py.
# Usage: run.sh <boink> <roc> <work dir> (scripts/boink-test.sh runs it from the repo root).
[ "$(uname)" = Linux ] || { echo "SKIP limits: it reads /proc (the tests of limit.zig run on each system)"; exit 0; }
exec python3 -I "$(dirname "$0")/limits.py" "$1" "$2" "$3"
