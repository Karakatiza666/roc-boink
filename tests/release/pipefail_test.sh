#!/usr/bin/env bash
# `clean` of scripts/release-lib.sh under pipefail, as scripts/release.sh calls it, on a roc log
# of some MiB with an error early: grep finds it and closes its input before the producer wrote
# the rest. A pipe `! printf ... | grep -q` then ends with 141 (SIGPIPE) and calls the log clean.
# Run from the repo root: bash tests/release/pipefail_test.sh
set -euo pipefail
. scripts/release-lib.sh

fails=0
check() { # NAME WANT(0 clean, 1 not) LOG
  local got=0
  clean "$3" || got=$?
  [ "$got" -ne 0 ] && got=1
  if [ "$got" -eq "$2" ]; then echo "[pipefail-test] ok: $1"; else echo "[pipefail-test] FAIL: $1: clean gave $got, want $2"; fails=$((fails + 1)); fi
}

filler=$(printf 'info: line %d of a long roc log\n' $(seq 120000)) # about 4 MiB
check "a long log without an error is clean" 0 "No errors found
$filler"
for i in 1 2 3; do
  check "a long log with an early error is not clean ($i)" 1 "── ✗ TYPE MISMATCH in app.roc
$filler"
  check "a long log with an early error count is not clean ($i)" 1 "── 3 errors and 0 warnings
$filler"
done
check "a short log with an error is not clean" 1 "── ✗ TYPE MISMATCH in app.roc"
echo "[pipefail-test] $([ $fails -eq 0 ] && echo pass || echo "fail: $fails")"
[ $fails -eq 0 ]
