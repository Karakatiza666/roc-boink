#!/usr/bin/env bash
# The watch of the folders of local packages in `boink dev`: idle.py, with a stand-in for roc.
# Usage: run.sh <boink> <roc> <work dir> (scripts/boink-test.sh runs it from the repo root).
exec python3 -I "$(dirname "$0")/idle.py" "$1" "$3"
