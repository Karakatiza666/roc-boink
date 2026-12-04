#!/usr/bin/env bash
# zig build e2e-native: build and run each tests/native/*.roc (TestHost programs that
# need no browser: await blocks, the await swap test with its host mutants, task logic
# under `Await.scripted`) and compare its output with <name>.expected. A program fails
# when it exits non-zero (a failed check crashes it) or its output differs, so the
# mutant reports of await_swap (law failures and broken promises per host mutant) are
# part of its golden. Built with --opt=dev: about 1 s each, where --opt=speed takes 75 s
# for await_swap and gives the same output. Usage: run.sh <roc> <out-dir>, from the repo
# root. Each program gets 60 s.
. "$(dirname "$0")/../../scripts/roc-env.sh"
set -u
roc=$1 out=$2
mkdir -p "$out"
start=$(date +%s)
fail=0 n=0
for src in tests/native/*.roc; do
  name=$(basename "$src" .roc)
  exe="$out/$name"
  n=$((n + 1))
  rm -f "$exe"
  log=$("$roc" build $ROC_LOWER --no-cache --opt=dev --output="$exe" "$src" 2>&1)
  if [ ! -x "$exe" ]; then
    printf '%s\n' "$log" >&2
    echo "e2e-native: $name did not build" >&2
    fail=1
    continue
  fi
  got=$(timeout 60 "$exe" 2>&1)
  code=$?
  if [ "$code" -ne 0 ]; then
    printf '%s\n' "$got" >&2
    echo "e2e-native: $name exited $code" >&2
    fail=1
  elif ! printf '%s\n' "$got" | diff -u "tests/native/$name.expected" - >&2; then
    echo "e2e-native: $name output differs from tests/native/$name.expected" >&2
    fail=1
  else
    echo "e2e-native: $name ok"
  fi
done
if [ $fail -eq 0 ]; then verdict=pass; else verdict=FAIL; fi
echo "e2e-native: $n programs, $verdict in $(($(date +%s) - start)) s"
exit $fail
