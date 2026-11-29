#!/usr/bin/env bash
# zig build spec-native (docs/BOINK_SPECS.md 16): run the specs natively with effects and
# compare their verdict lines with the goldens beside them (scripts/spec-verdict.sh,
# BOINK_SPECS 3.4). The specs: examples/*/specs/*.scm and tests/spec/specs/*.scm. Each
# spec's app is its `(setup (app "PATH"))`; each app is built once on the spec platform
# (`--replace-dep`, so the app's source does not change), linked with the spec host, and
# run on each of its specs, 60 s each. Then a mutant: a changed golden line must fail.
# Usage: run.sh <roc> <zig> <out-dir>; run from the repo root. BLESS=1 writes the goldens.
set -u
roc=$1 zig=$2 out=$3
mkdir -p "$out"
host="$out/host.o"
if ! "$zig" build-obj platforms/spec/host/main.zig -lc -O ReleaseSafe -femit-bin="$host"; then
  echo "spec-native: the spec host did not build" >&2
  exit 1
fi
# The app of a spec: its `(setup (app "PATH"))` of the html vocabulary (not a `dvui` one).
app_of() { grep -o '(app "[^"]*"[^)]*)' "$1" | grep -v ' dvui *)$' | sed 's/^(app "\([^"]*\)".*/\1/' | head -1; }
specs=(examples/*/specs/*.scm tests/spec/specs/*.scm)
fail=0
built=" "
emit=
for spec in "${specs[@]}"; do
  [ -f "$spec" ] || continue
  app=$(app_of "$spec")
  # A spec with no html app (a page of an external server, BOINK_SPECS 6.6) runs nothing here;
  # when its `(hosts ...)` leaves out native, its one `skip` line comes from Emit.driver
  # (tests/spec/emit.roc, built once when a spec needs it).
  if [ -z "$app" ]; then
    if [ -z "$emit" ]; then
      emit="$out/emit"
      rm -f "$emit"
      "$roc" build --output="$emit" tests/spec/emit.roc >"$out/emit.build" 2>&1
      [ -x "$emit" ] || { cat "$out/emit.build" >&2; echo "spec-native: tests/spec/emit.roc did not build" >&2; exit 1; }
    fi
    base=$(basename "$spec" .scm)
    rm -f "$out/lines/$base.refused"
    "$emit" --host native --driver --out "$out/lines" "$spec" || { fail=1; continue; }
    if grep -q '^skip ' "$out/lines/$base.refused" 2>/dev/null; then
      cp "$out/lines/$base.refused" "$out/$base.native"
      if scripts/spec-verdict.sh native "$spec" "$out/$base.native"; then
        echo "spec-native: $spec ok ($(cat "$out/$base.native"))"
      else
        fail=1
      fi
      continue
    fi
  fi
  [ -n "$app" ] && [ -f "$app" ] || { echo "spec-native: $spec: no app (setup (app \"PATH\"))" >&2; fail=1; continue; }
  name=$(basename "${app%/app.roc}" .roc)
  exe="$out/$name"
  case $built in *" $app "*) ;; *)
    rm -f "$exe.a" "$exe"
    log=$("$roc" build --opt=dev --target=x64glibc --replace-dep ./platforms/web/main.roc ./platforms/spec/main.roc --output="$exe.a" "$app" 2>&1)
    if [ ! -f "$exe.a" ]; then
      printf '%s\n' "$log" >&2
      echo "spec-native: $app did not build on the spec platform" >&2
      fail=1
      continue
    fi
    if ! "$zig" build-exe "$host" "$exe.a" -lc -femit-bin="$exe" >&2; then
      echo "spec-native: $app did not link" >&2
      fail=1
      continue
    fi
    built="$built$app "
  esac
  got="$out/$(basename "$spec" .scm).native"
  # Exit 1 is a failed spec, which its golden may expect; more is a crash or the time limit.
  timeout 60 "$exe" "$spec" >"$got"
  rc=$?
  if [ $rc -gt 1 ]; then
    echo "spec-native: $spec: the runner exited $rc" >&2
    fail=1
  elif scripts/spec-verdict.sh native "$spec" "$got"; then
    echo "spec-native: $spec ok ($(tail -1 "$got"))"
  else
    fail=1
  fi
done
# The mutant: the first spec's golden with one line changed must fail the compare.
spec=${specs[0]}
if [ $fail = 0 ] && [ -z "${BLESS:-}" ]; then
  sed '2s/$/ (mutant)/' "${spec%.scm}.verdict" >"$out/mutant.verdict"
  if scripts/spec-verdict.sh native "$spec" "$out/$(basename "$spec" .scm).native" "$out/mutant.verdict" 2>/dev/null; then
    echo "spec-native: the mutant (a changed golden line) was not killed" >&2
    fail=1
  else
    echo "spec-native: mutant (a changed golden line of $spec) killed"
  fi
fi
exit $fail
