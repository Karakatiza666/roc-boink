#!/usr/bin/env bash
# A component behaves the same in a directory and under another name (alias.py).
# Usage: run.sh <boink> <roc> <work dir>
exec python3 -I "$(dirname "$0")/alias.py" "$(realpath "$1")" "$(dirname "$0")/.." "$3"
