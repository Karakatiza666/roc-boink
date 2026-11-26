#!/usr/bin/env bash
# zig build spec-native (docs/BOINK_SPECS.md 16): run each web example's specs
# natively with effects. For every examples/NAME/specs/ with an examples/NAME.roc,
# build the app on the spec platform (`--replace-dep`, so the app's source does
# not change), link it with the spec host, and run it over its specs. Each run
# gets 60 s. Usage: run.sh <roc> <zig> <out-dir>; run from the repo root.
set -u
roc=$1 zig=$2 out=$3
mkdir -p "$out"
host="$out/host.o"
if ! "$zig" build-obj platforms/spec/host/main.zig -lc -O ReleaseSafe -femit-bin="$host"; then
  echo "spec-native: the spec host did not build" >&2
  exit 1
fi
fail=0
for dir in examples/*/specs; do
  name=$(basename "$(dirname "$dir")")
  app="examples/$name.roc"
  [ -f "$app" ] || continue
  specs=("$dir"/*.scm)
  [ -f "${specs[0]}" ] || continue
  rm -f "$out/$name.a" "$out/$name"
  log=$("$roc" build --opt=dev --target=x64glibc --replace-dep ./platforms/web/main.roc ./platforms/spec/main.roc --output="$out/$name.a" "$app" 2>&1)
  if [ ! -f "$out/$name.a" ]; then
    printf '%s\n' "$log" >&2
    echo "spec-native: $name did not build on the spec platform" >&2
    fail=1
    continue
  fi
  if ! "$zig" build-exe "$host" "$out/$name.a" -lc -femit-bin="$out/$name" >&2; then
    echo "spec-native: $name did not link" >&2
    fail=1
    continue
  fi
  if timeout 60 "$out/$name" "${specs[@]}"; then
    echo "spec-native: $name ok (${#specs[@]} spec(s))"
  else
    echo "spec-native: $name failed" >&2
    fail=1
  fi
done
exit $fail
