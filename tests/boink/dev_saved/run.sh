#!/usr/bin/env bash
# A file that is saved while `boink dev` builds: saved.py, with stand-ins for roc.
# Usage: run.sh <boink> <roc> <work dir> (scripts/boink-test.sh runs it from the repo root).
exec python3 -I "$(dirname "$0")/saved.py" "$1" "$3"
