#!/usr/bin/env bash
# Build and run each tests/dvui/scripted/*.roc (task logic under `Io.scripted`,
# no host) and compare its output with <name>.expected. Usage: run.sh <roc> <out-dir>
# Run from the repo root. Each program gets 60 s.
. "$(dirname "$0")/../../../scripts/roc-env.sh"
set -u
roc=$1 out=$2
mkdir -p "$out"
fail=0
for src in tests/dvui/scripted/*.roc; do
  name=$(basename "$src" .roc)
  exe="$out/$name"
  rm -f "$exe"
  log=$("$roc" build $ROC_LOWER --no-cache --output="$exe" "$src" 2>&1)
  if [ ! -x "$exe" ]; then
    printf '%s\n' "$log" >&2
    echo "scripted: $name did not build" >&2
    fail=1
    continue
  fi
  got=$(timeout 60 "$exe" 2>&1)
  want=$(cat "tests/dvui/scripted/$name.expected")
  if [ "$got" = "$want" ]; then
    echo "scripted: $name ok"
  else
    printf 'scripted: %s output differs\n  want: %s\n  got:  %s\n' "$name" "$want" "$got" >&2
    fail=1
  fi
done
exit $fail
