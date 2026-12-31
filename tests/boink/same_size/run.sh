#!/usr/bin/env bash
# An edit that keeps the size of a file, such as 1.5 to 1.7: saves.py.
# Usage: run.sh <boink> <roc> <work dir> (scripts/boink-test.sh runs it from the repo root).
exec python3 -I "$(dirname "$0")/saves.py" "$1" "$2" "$3"
