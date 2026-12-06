#!/usr/bin/env bash
# zig build e2e-native: build and run each tests/native/*.roc (TestHost programs that
# need no browser: await blocks, the await swap test with its host mutants, task logic
# under `Await.scripted`, the build stop of a raw text element) and compare its output
# with <name>.expected. A program fails when its build has errors, when its exit code is
# not the one of <name>.code (0 without that file: a failed check crashes it) or when its
# output differs, so the
# mutant reports of await_swap (law failures and broken promises per host mutant) are
# part of its golden. Built with --opt=dev: about 1 s each, where --opt=speed takes 75 s
# for await_swap and gives the same output. Then one mutant: raw_text_stop on a copy of
# packages/ whose View.raw_hole has no stop must fail. Usage: run.sh <roc> <out-dir>, from the
# repo root. Each program gets 60 s.
. "$(dirname "$0")/../../scripts/roc-env.sh"
set -u
roc=$1 out=$2
mkdir -p "$out"
# Absolute paths: the mutant runs in its own directory.
out=$(cd "$out" && pwd)
case $roc in */*) roc=$(cd "$(dirname "$roc")" && pwd)/$(basename "$roc") ;; esac
start=$(date +%s)
fail=0 n=0
# check NAME SRC EXE: build SRC to EXE, run it, compare with tests/native/NAME.{code,expected}.
check() {
  local name=$1 src=$2 exe=$3 log rc errs got code want=0
  rm -f "$exe"
  log=$("$roc" build $ROC_LOWER --no-cache --opt=dev --output="$exe" "$src" 2>&1)
  rc=$?
  # roc writes an exe also when the program has errors; it crashes at run time and can exit
  # with the code of <name>.code. So a build with errors fails: exit 1 (2 is warnings only),
  # or a count of errors in the summary line ("1 error and 0 warnings found").
  errs=$(printf '%s\n' "$log" | sed -n 's/^\([0-9][0-9]*\) errors\{0,1\} and .*/\1/p' | tail -n 1)
  if [ ! -x "$exe" ] || { [ "$rc" -ne 0 ] && [ "$rc" -ne 2 ]; } || [ "${errs:-0}" -ne 0 ]; then
    printf '%s\n' "$log" >&2
    echo "e2e-native: $name did not build" >&2
    return 1
  fi
  got=$(timeout 60 "$exe" 2>&1)
  code=$?
  [ ! -f "tests/native/$name.code" ] || want=$(cat "tests/native/$name.code")
  if [ "$code" -ne "$want" ]; then
    printf '%s\n' "$got" >&2
    echo "e2e-native: $name exited $code, not $want" >&2
    return 1
  elif ! printf '%s\n' "$got" | diff -u "tests/native/$name.expected" - >&2; then
    echo "e2e-native: $name output differs from tests/native/$name.expected" >&2
    return 1
  fi
}
for src in tests/native/*.roc; do
  name=$(basename "$src" .roc)
  n=$((n + 1))
  if check "$name" "$src" "$out/$name"; then echo "e2e-native: $name ok"; else fail=1; fi
done
# The mutant: View.raw_hole without the stop of a raw text element (RX1).
m=$out/mutant-stop
rm -rf "$m"
mkdir -p "$m/tests/native"
cp -r packages "$m/packages"
cp tests/native/raw_text_stop.* "$m/tests/native/"
if ! python3 -I - "$m/packages/core/View.roc" <<'PY'; then
import sys
p = sys.argv[1]
s = open(p).read()
old = "if cs.all(|c| is_text_child(c)) {"
assert s.count(old) == 1, "the stop mutant does not apply: " + old
open(p, "w").write(s.replace(old, "if cs.all(|c| is_text_child(c)) or cs.is_empty() == Bool.False {"))
PY
  echo "e2e-native: the stop mutant does not apply (packages/core/View.roc changed)" >&2
  fail=1
elif (cd "$m" && check raw_text_stop tests/native/raw_text_stop.roc "$m/raw_text_stop") 2>/dev/null; then
  echo "e2e-native: the mutant (View.raw_hole without the raw text stop) was not killed" >&2
  fail=1
else
  echo "e2e-native: mutant (View.raw_hole without the raw text stop) killed"
fi
if [ $fail -eq 0 ]; then verdict=pass; else verdict=FAIL; fi
echo "e2e-native: $n programs, $verdict in $(($(date +%s) - start)) s"
exit $fail
