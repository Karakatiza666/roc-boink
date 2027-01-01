#!/usr/bin/env bash
# A save that first empties the file, as many editors do: saves.py.
# Usage: run.sh <boink> <roc> <work dir> (scripts/boink-test.sh runs it from the repo root).
exec python3 -I "$(dirname "$0")/saves.py" "$1" "$2" "$3"
