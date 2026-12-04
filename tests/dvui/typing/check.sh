#!/usr/bin/env bash
# Typed Dvui props (docs/gpu/DESIGN.md 4.9): every bad_*.roc here must fail
# `roc check` with each `# expect:` text (separated by " | ") in its output, and
# every ok_*.roc must check clean. Usage: check.sh <roc>. Run from the repo root.
. "$(dirname "$0")/../../../scripts/roc-env.sh"
set -u
roc=$1
dir=tests/dvui/typing
fail=0
n=0
for f in "$dir"/bad_*.roc; do
  out=$(timeout 120 "$roc" check $ROC_LOWER --no-cache "$f" 2>&1)
  rc=$?
  want=$(sed -n 's/^# expect: //p' "$f")
  if [ $rc -eq 0 ]; then
    echo "typing: $f: checks clean, a compile error was expected" >&2
    fail=1
    continue
  fi
  IFS='|' read -ra parts <<<"$want"
  for p in "${parts[@]}"; do
    p=$(echo "$p" | sed 's/^ *//; s/ *$//')
    if ! grep -qF -- "$p" <<<"$out"; then
      printf '%s\n' "$out" | tail -n 30 >&2
      echo "typing: $f: the error does not name \"$p\"" >&2
      fail=1
    fi
  done
  n=$((n + 1))
done
for f in "$dir"/ok_*.roc; do
  if ! out=$(timeout 120 "$roc" check $ROC_LOWER --no-cache "$f" 2>&1); then
    printf '%s\n' "$out" | tail -n 30 >&2
    echo "typing: $f: does not check clean" >&2
    fail=1
  fi
done
echo "typing: $n wrong-prop cases fail as expected, ok cases check clean"
exit $fail
