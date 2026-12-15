#!/usr/bin/env bash
# The Roc side of the mobile package: `roc check`, `roc test` and `roc fmt --check` of packages/mobile, then the typing cases. Usage: check.sh <roc>. Run from the repo root.
. "$(dirname "$0")/../../scripts/roc-env.sh"
set -u
roc=$1
fail=0
run() {
  local log
  if log=$(timeout 300 "$@" 2>&1); then
    printf '%s\n' "$log" | tail -n 1
    return 0
  fi
  printf '%s\n' "$log" | tail -n 40 >&2
  echo "mobile-check: failed: $*" >&2
  fail=1
  return 1
}
run "$roc" check $ROC_LOWER --no-cache packages/mobile/main.roc
run "$roc" test $ROC_LOWER packages/mobile/main.roc
run "$roc" fmt --check packages/mobile
run bash tests/mobile/typing/check.sh "$roc"
[ $fail -eq 0 ] && echo "mobile-check: ok"
exit $fail
