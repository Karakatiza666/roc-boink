#!/usr/bin/env bash
# zig build spec-native (docs/BOINK_SPECS.md 16): run the specs natively with effects and
# compare their verdict lines with the goldens beside them (scripts/spec-verdict.sh,
# BOINK_SPECS 3.4). The specs: examples/*/specs/*.scm and tests/spec/specs/*.scm. Each
# spec's app is its `(setup (app "PATH"))`; each app is built once on the spec platform
# (`--replace-dep`, so the app's source does not change), linked with the spec host, and
# run on each of its specs, 60 s each. Then the mutants: a changed golden line must fail, and
# so must this script when it skips every spec with a `(hosts ...)`
# (tests/spec/specs/hosts.scm names native, so its skip line then differs from its golden).
# Usage: run.sh <roc> <zig> <out-dir>; run from the repo root. BLESS=1 writes the goldens.
# SPECS="A.scm ...": only these specs, no mutant.
# The counts compare of `expect-react` (scripts/spec-verdict.sh, docs/BOINK_SPECS.md 17.5) is
# checked on tests/spec/specs/react.scm's native lines against three changed counts goldens:
# a count of an `:at-most` kind below the run's (the run rose: fails), above it (a drop:
# passes), and an exact count above the run's (a drop of an exact kind: fails).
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
mutant=1
if [ -n "${SPECS:-}" ]; then
  read -r -a specs <<<"$SPECS"
  mutant=0
fi
fail=0
built=" "
ran=""
# Emit.driver decides for every spec whether native runs it (tests/spec/emit.roc): a spec whose
# `(hosts ...)` leaves out native (a page of an external server, BOINK_SPECS 6.6; a web-only
# spec, 6.11) gets its one `skip` line, and its app is not built. Every other spec runs.
emit="$out/emit"
rm -f "$emit"
"$roc" build --output="$emit" tests/spec/emit.roc >"$out/emit.build" 2>&1
[ -x "$emit" ] || { cat "$out/emit.build" >&2; echo "spec-native: tests/spec/emit.roc did not build" >&2; exit 1; }
for spec in "${specs[@]}"; do
  [ -f "$spec" ] || continue
  app=$(app_of "$spec")
  base=$(basename "$spec" .scm)
  rm -f "$out/lines/$base.refused"
  "$emit" --host native --driver --out "$out/lines" "$spec" || { fail=1; continue; }
  # (the skip check)
  if grep -q '^skip ' "$out/lines/$base.refused" 2>/dev/null; then
    cp "$out/lines/$base.refused" "$out/$base.native"
    if scripts/spec-verdict.sh native "$spec" "$out/$base.native"; then
      echo "spec-native: $spec ok ($(cat "$out/$base.native"))"
    else
      fail=1
    fi
    continue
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
    [ -n "$ran" ] || ran=$spec
  else
    fail=1
  fi
done
# The mutant: the golden of the first spec that ran (not a skip line, which passes with any
# golden) with one line changed must fail the compare.
spec=$ran
if [ $fail = 0 ] && [ -z "${BLESS:-}" ] && [ -z "$spec" ]; then
  echo "spec-native: the mutant (a changed golden line) has no spec that ran" >&2
  fail=1
elif [ $fail = 0 ] && [ -z "${BLESS:-}" ]; then
  sed '2s/$/ (mutant)/' "${spec%.scm}.verdict" >"$out/mutant.verdict"
  if scripts/spec-verdict.sh native "$spec" "$out/$(basename "$spec" .scm).native" "$out/mutant.verdict" 2>/dev/null; then
    echo "spec-native: the mutant (a changed golden line) was not killed" >&2
    fail=1
  else
    echo "spec-native: mutant (a changed golden line of $spec) killed"
  fi
  # This script with every spec that has a `(hosts ...)` skipped: before the skip check, such a
  # spec takes the skip line of a runner it does not name (the desktop's). On
  # tests/spec/specs/hosts.scm, `(hosts native web)`, that line names native, which
  # spec-verdict.sh refuses from the native runner.
  m="$out/mutant-hosts"
  mkdir -p "$m"
  line='  grep -qF "(hosts " "$spec" && "$emit" --host desktop --driver --out "$out/lines" "$spec"'
  printf '%s\n' "$line" >"$m/line"
  sed "/^  # (the skip check)\$/r $m/line" "$0" >"$m/run.sh"
  if [ "$(grep -cxF -- "$line" "$m/run.sh")" != 1 ]; then
    echo "spec-native: the mutant (every (hosts ...) spec skipped) does not apply (run.sh changed)" >&2
    fail=1
  elif SPECS=tests/spec/specs/hosts.scm timeout 300 bash "$m/run.sh" "$roc" "$zig" "$m/out" >"$m/log" 2>&1; then
    echo "spec-native: the mutant (every (hosts ...) spec skipped) was not killed" >&2
    fail=1
  else
    echo "spec-native: mutant (every (hosts ...) spec skipped) killed: $(grep -m1 'hosts.scm' "$m/log")"
  fi
  # The counts compare (RT1b) on react.scm's lines: "add" is `:at-most calls writes`, "plus"
  # exact. counts_case WHAT CHECKPOINT D WANT: the golden with D added to CHECKPOINT's `calls`
  # must give WANT (pass or fail).
  r=tests/spec/specs/react
  counts_case() {
    awk -v cp="react \"$2\" calls" -v d="$3" '{ n = split($0, w, " ") } index($0, cp " ") == 1 && n == 4 { $0 = cp " " (w[4] + d) } { print }' "$r.native.counts" >"$out/react.counts-case"
    if cmp -s "$r.native.counts" "$out/react.counts-case"; then
      echo "spec-native: the counts case ($1) does not apply (react.native.counts changed)" >&2
      fail=1
      return
    fi
    if scripts/spec-verdict.sh native "$r.scm" "$out/react.native" "$r.verdict" "$out/react.counts-case" 2>/dev/null; then got=pass; else got=fail; fi
    if [ "$got" = "$4" ]; then
      echo "spec-native: counts compare: $1: $got"
    else
      echo "spec-native: counts compare: $1: $got, $4 expected" >&2
      fail=1
    fi
  }
  counts_case "an at-most count that rose" add -1 fail
  counts_case "an at-most count that dropped" add 1 pass
  counts_case "an exact count that dropped" plus 1 fail
fi
exit $fail
