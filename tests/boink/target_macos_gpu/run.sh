#!/usr/bin/env bash
# GPU2: the GPU group on the macOS schema (the twin of tests/spec/specs/gpu_unsupported.scm).
# Usage: run.sh <boink> <roc> <work dir>
#   1. the platform line of app.roc picks the macos schema: Gpu.roc and Gpu.roc.map;
#   2. `roc check` of app.roc on the macOS platform.
. "$(dirname "$0")/../../../scripts/roc-env.sh"
set -u
boink=$1 roc=$2 work=$3
case=$(cd "$(dirname "$0")" && pwd)
rm -rf "$work"
mkdir -p "$work"
cp "$case/Gpu.boink" "$case/app.roc" "$work/"
fail=0
(cd "$work" && timeout 20 "$boink" emit --out=. Gpu.boink) || { echo "boink emit failed"; exit 1; }
for f in Gpu.roc Gpu.roc.map; do
  diff -u "$case/$f" "$work/$f" | head -60 || true
  cmp -s "$case/$f" "$work/$f" || { echo "$f differs"; fail=1; }
done
out=$(timeout 300 "$roc" check $ROC_LOWER "$case/app.roc" 2>&1)
if printf '%s\n' "$out" | grep -q '^No errors found'; then echo "PASS roc check $case/app.roc"; else echo "FAIL roc check"; printf '%s\n' "$out" | head -40; fail=1; fi
exit $fail
