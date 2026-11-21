#!/usr/bin/env bash
# Tests of shpc (docs/SHPC_DESIGN.md 8). Usage: shpc-test.sh <shpc> <roc>
#
# tests/shpc/<case>/ holds one Foo.shp (or a link to one) and either
#   Foo.roc and Foo.roc.map: the output, compared byte for byte, or
#   messages.txt: shpc must fail with exactly these messages.
# Then `roc check` of each examples/<app>/ that has .shp files.
# Run from the repo root. Writes only under .tmp/shpc-test/.
set -u
shpc=$(cd "$(dirname "$1")" && pwd)/$(basename "$1")
roc=$2
root=$(cd "$(dirname "$0")/.." && pwd)
cd "$root"
work=$root/.tmp/shpc-test
rm -rf "$work"
mkdir -p "$work"
export TMPDIR=$root/.tmp/tmp
mkdir -p "$TMPDIR"
fail=0
# roc check reports errors with exit 0: read its summary.
roc_check() {
  local out
  out=$(timeout 300 "$roc" check "$1" 2>&1)
  if printf '%s\n' "$out" | grep -q '^No errors found'; then
    echo "PASS roc check $1"
  else
    echo "FAIL roc check $1"; printf '%s\n' "$out" | head -40; fail=1
  fi
}
for case in tests/shpc/*/; do
  name=$(basename "$case")
  shp=$(ls "$case"*.shp 2>/dev/null | head -1)
  if [ -z "$shp" ]; then echo "FAIL $name: no .shp"; fail=1; continue; fi
  base=$(basename "$shp" .shp)
  mkdir -p "$work/$name"
  cp -L "$shp" "$work/$name/$base.shp"
  if [ -f "$case/messages.txt" ]; then
    got=$(cd "$work/$name" && timeout 20 "$shpc" emit "$base.shp" 2>&1 >/dev/null)
    status=$?
    if [ $status -ne 1 ]; then echo "FAIL $name: exit $status, want 1"; fail=1; continue; fi
    if ! diff -u <(printf '%s\n' "$(cat "$case/messages.txt")") <(printf '%s\n' "$got") >"$work/$name.diff"; then
      echo "FAIL $name: messages differ"; cat "$work/$name.diff"; fail=1; continue
    fi
  else
    if ! (cd "$work/$name" && timeout 20 "$shpc" build "$base.shp"); then echo "FAIL $name: shpc failed"; fail=1; continue; fi
    ok=1
    for f in "$base.roc" "$base.roc.map"; do
      if ! diff -u "$case/$f" "$work/$name/$f" >"$work/$name.diff"; then
        echo "FAIL $name: $f differs"; head -60 "$work/$name.diff"; ok=0; fail=1
      fi
    done
    [ $ok = 1 ] || continue
    # A case with an app.roc: the checked-in output compiles.
    [ -f "$case/app.roc" ] && roc_check "$case/app.roc"
  fi
  echo "PASS $name"
done
# The .shp examples compile.
for dir in examples/*/; do
  compgen -G "$dir*.shp" >/dev/null || continue
  if ! timeout 20 "$shpc" build "$dir"; then echo "FAIL $dir: shpc failed"; fail=1; continue; fi
  roc_check "${dir}app.roc"
done
exit $fail
