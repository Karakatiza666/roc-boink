#!/usr/bin/env bash
# The Roc side of the desktop platform (docs/gpu/DESIGN.md phase 4): `roc check` of
# every examples/dvui/*_l3/*.roc, pages_l3/app.roc and tailwind_l3/todos.roc (a warning fails it: roc exits 2), then `roc test` of
# packages/dvui, tests/unit/dvui, the platform, and every example with expects
# (their `TestHost.tasks` expects), the typed-prop cases of tests/dvui/typing
# (each bad_*.roc must fail with its expected message), then `roc build --target=x64glibc --opt=speed` of
# every example to build/dvui-check/<name>.a (lambda-set specialization is where
# the compiler has crashed on this platform; `-j1` because with several worker
# threads such a crash comes and goes from run to run). Usage: check.sh <roc>. Run from the
# repo root. Each command gets 300 s.
. "$(dirname "$0")/../../scripts/roc-env.sh"
set -u
roc=$1
fail=0
n=0
run() {
  local log
  if log=$(timeout 300 "$@" 2>&1); then
    LAST=$(printf '%s\n' "$log" | tail -n 1)
    return 0
  fi
  printf '%s\n' "$log" | tail -n 40 >&2
  echo "dvui-check: failed: $*" >&2
  fail=1
  return 1
}
for src in $(ls examples/dvui/*_l3/*.roc | grep -v -e /pages_l3/ -e /tailwind_l3/) examples/dvui/pages_l3/app.roc examples/dvui/tailwind_l3/todos.roc; do
  run "$roc" check $ROC_LOWER --no-cache "$src" && n=$((n + 1))
done
echo "dvui-check: $n examples check clean"
for t in packages/dvui/main.roc tests/unit/dvui/main.roc platforms/dvui/main.roc $(grep -l '^expect' $(ls examples/dvui/*_l3/*.roc | grep -v -e /pages_l3/ -e /tailwind_l3/) examples/dvui/pages_l3/app.roc); do
  run "$roc" test $ROC_LOWER "$t" && echo "dvui-check: $t: $LAST"
done
run bash tests/dvui/typing/check.sh "$roc" && echo "dvui-check: $LAST"
# One draw branch for dev and release builds (DV13): `view_for_host` reads `ops` in every build.
if sed -n '/^view_for_host = /,/^$/p' platforms/dvui/main.roc | grep -q 'main\.?dev' || ! sed -n '/^view_for_host = /,/^$/p' platforms/dvui/main.roc | grep -q 'main\.?ops'; then
  echo "dvui-check: failed: view_for_host must read main.?ops in every build" >&2
  fail=1
fi
mkdir -p build/dvui-check
n=0
for src in $(ls examples/dvui/*_l3/*.roc | grep -v -e /pages_l3/ -e /tailwind_l3/) examples/dvui/pages_l3/app.roc examples/dvui/tailwind_l3/todos.roc; do
  case $src in */app.roc) stem=$(basename "$(dirname "$src")");; */tailwind_l3/todos.roc) stem=todos-tw;; *) stem=$(basename "$src" .roc);; esac
  run "$roc" build $ROC_LOWER --no-cache -j1 --target=x64glibc --opt=speed "--output=build/dvui-check/$stem.a" "$src" && n=$((n + 1))
done
echo "dvui-check: $n examples build at --opt=speed"
exit $fail
