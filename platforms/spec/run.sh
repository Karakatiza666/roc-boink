#!/usr/bin/env bash
# zig build spec-native (docs/BOINK_SPECS.md 16): run the specs natively with effects and
# compare their verdict lines with the goldens beside them (scripts/spec-verdict.sh,
# BOINK_SPECS 3.4). The specs: examples/*/specs/*.scm and tests/spec/specs/*.scm. Each
# spec's app is its `(setup (app "PATH"))` (app_of below); each app is built once on the spec platform
# (`--replace-dep`, so the app's source does not change), linked with the spec host, and
# run on each of its specs, 60 s each. Then the mutants: a changed golden line must fail, and
# so must this script when it skips every spec with a `(hosts ...)`
# (tests/spec/specs/hosts.scm names native, so its skip line then differs from its golden).
# An app in a directory of .boink templates is built by boink (`boink build`, as the Blitz
# spec driver scripts/spec-driver.sh does), so the template apps run here too.
# Usage: run.sh <roc> <zig> <out-dir> [<boink>]; run from the repo root. BLESS=1 writes the
# goldens. boink: the 4th argument, else BOINK, else zig-out/bin/boink.
# SPECS="A.scm ...": only these specs, no mutant.
# SPEC_OPT=speed (default dev): the --opt of the app builds (the ci step roc-repros uses it).
# Then the counts of the `expect-react` checkpoints: scripts/react.sh check over this run's
# outputs, against the records DIR/NAME.react (docs/BOINK_SPECS.md 17.5). Its mutants are
# changed records of tests/spec/specs/react.scm, checked against its native output: an exact
# count that rose or dropped fails, an `:at-most` count that rose fails and one that dropped
# passes, and a record row of a checkpoint the run does not print fails.
. "$(dirname "$0")/../../scripts/roc-env.sh"
set -u
roc=$1 zig=$2 out=$3 boink=${4:-${BOINK:-zig-out/bin/boink}}
mkdir -p "$out"
host="$out/host.o"
if ! "$zig" build-obj platforms/spec/host/main.zig -lc -O ReleaseSafe -femit-bin="$host"; then
  echo "spec-native: the spec host did not build" >&2
  exit 1
fi
# The app of a spec: its `(setup (app "PATH"))` of the html vocabulary (not a `dvui` one). An
# example's spec with no `(app ...)` tests the app.roc above its specs/ directory, as under
# `boink test`.
app_of() {
  if grep -q '(app "' "$1"; then
    grep -o '(app "[^"]*"[^)]*)' "$1" | grep -v ' dvui *)$' | sed 's/^(app "\([^"]*\)".*/\1/' | head -1
  else
    case $1 in examples/*/specs/*.scm) echo "${1%/specs/*}/app.roc" ;; esac
  fi
}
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
"$roc" build $ROC_LOWER --output="$emit" tests/spec/emit.roc >"$out/emit.build" 2>&1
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
    cmd=("$roc" build $ROC_LOWER)
    compgen -G "$(dirname "$app")/*.boink" >/dev/null && cmd=("$boink" build --roc="$roc")
    log=$("${cmd[@]}" --opt=${SPEC_OPT:-dev} --target=x64glibc --replace-dep ./platforms/web/main.roc ./platforms/spec/main.roc --output="$exe.a" "$app" 2>&1)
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
# The counts (BOINK_SPECS 17.5): the react lines of every spec that ran against its record.
ranspecs=()
for spec in "${specs[@]}"; do [ -f "$spec" ] && ranspecs+=("$spec"); done
if [ ${#ranspecs[@]} -gt 0 ] && ! scripts/react.sh check --runner native --out "$out" "${ranspecs[@]}"; then
  echo "spec-native: the counts differ from the records (scripts/react.sh check)" >&2
  fail=1
fi
# The mutant: the golden of the first spec that ran (not a skip line, which passes with any
# golden) with one line changed must fail the compare.
# SPECS (no mutant) leaves them out.
spec=$ran
if [ $mutant = 1 ] && [ $fail = 0 ] && [ -z "${BLESS:-}" ] && [ -z "$spec" ]; then
  echo "spec-native: the mutant (a changed golden line) has no spec that ran" >&2
  fail=1
elif [ $mutant = 1 ] && [ $fail = 0 ] && [ -z "${BLESS:-}" ]; then
  sed '2s/$/ (mutant)/' "${spec%.scm}.verdict" >"$out/mutant.verdict"
  if scripts/spec-verdict.sh native "$spec" "$out/$(basename "$spec" .scm).native" "$out/mutant.verdict" 2>/dev/null; then
    echo "spec-native: the mutant (a changed golden line) was not killed" >&2
    fail=1
  else
    echo "spec-native: mutant (a changed golden line of $spec) killed"
  fi
  # This script with every spec that has a `(hosts ...)` skipped: before the skip check, such a
  # spec takes the skip line of a runner it does not name (the Blitz host's). On
  # tests/spec/specs/hosts.scm, `(hosts native web)`, that line names native, which
  # spec-verdict.sh refuses from the native runner.
  m="$out/mutant-hosts"
  mkdir -p "$m"
  line='  grep -qF "(hosts " "$spec" && "$emit" --host blitz --driver --out "$out/lines" "$spec"'
  printf '%s\n' "$line" >"$m/line"
  sed "/^  # (the skip check)\$/r $m/line" "$0" >"$m/run.sh"
  if [ "$(grep -cxF -- "$line" "$m/run.sh")" != 1 ]; then
    echo "spec-native: the mutant (every (hosts ...) spec skipped) does not apply (run.sh changed)" >&2
    fail=1
  elif SPECS=tests/spec/specs/hosts.scm timeout 300 bash "$m/run.sh" "$roc" "$zig" "$m/out" "$boink" >"$m/log" 2>&1; then
    echo "spec-native: the mutant (every (hosts ...) spec skipped) was not killed" >&2
    fail=1
  else
    echo "spec-native: mutant (every (hosts ...) spec skipped) killed: $(grep -m1 'hosts.scm' "$m/log")"
  fi
  # RX1: TestHost's DOM with the children of a raw text element as they are, not one text
  # without a value that would end it: tests/spec/specs/raw_text.scm, in a copy of the tree
  # whose packages have the mutant, fails at its XS1 step.
  m="$(cd "$out" && pwd)/mutant-raw"
  rm -rf "$m"
  mkdir -p "$m/platforms" "$m/tests/spec/specs"
  cp -r packages "$m/packages"
  cp -r platforms/web platforms/spec "$m/platforms/"
  cp -r tests/spec/raw_text tests/spec/emit.roc "$m/tests/spec/"
  cp tests/spec/specs/raw_text.scm tests/spec/specs/raw_text.verdict "$m/tests/spec/specs/"
  ln -s "$PWD/scripts" "$m/scripts"
  abs() { case $1 in */*) echo "$(cd "$(dirname "$1")" && pwd)/$(basename "$1")" ;; *) echo "$1" ;; esac; }
  mroc=$(abs "$roc") mzig=$(abs "$zig")
  if ! python3 -I - "$m/packages/core/TestHost.roc" <<'PY'; then
import sys
p = sys.argv[1]
s = open(p).read()
old = "if own == Html and View.is_raw_text(tag) and texts.len() == lcs.len() {"
assert s.count(old) == 1, "the raw text mutant does not apply: " + old
open(p, "w").write(s.replace(old, "if Bool.False {"))
PY
    echo "spec-native: the mutant (TestHost's raw text as its children) does not apply (TestHost.roc changed)" >&2
    fail=1
  else
    (cd "$m" && SPECS=tests/spec/specs/raw_text.scm timeout 300 bash platforms/spec/run.sh "$mroc" "$mzig" "$m/out" >"$m/log" 2>&1)
    # Killed: the spec ran and failed at a step (not a build error).
    if killed=$(grep -m1 '^fail ' "$m/out/raw_text.native" 2>/dev/null); then
      echo "spec-native: mutant (TestHost's raw text as its children) killed: $killed"
    else
      cat "$m/log" >&2
      echo "spec-native: the mutant (TestHost's raw text as its children) was not killed at a step" >&2
      fail=1
    fi
  fi
  # RT1: the router's host in the native runner (`boink.nav`, packages/spec/Native.roc), in a
  # copy of the tree whose Native.roc has the mutant: examples/navigation_l3/specs/navigation.scm
  # fails at a step. `back` and `forward` that answer with no `pop`, and a `replace` that pushes.
  # native_mutant WHAT OLD NEW COUNT DIR SPEC FILE...: the same in a copy of the tree with SPEC's
  # files (its .scm, its .verdict and the FILEs, paths of the tree). nav_mutant is it for navigation.scm.
  native_mutant() {
    local what=$1 old=$2 new=$3 count=$4 dir=$5 spec=$6 f
    shift 6
    local m
    m="$(cd "$out" && pwd)/$dir"
    rm -rf "$m"
    mkdir -p "$m/platforms" "$m/tests/spec"
    cp -r packages "$m/packages"
    cp -r platforms/web platforms/spec "$m/platforms/"
    cp tests/spec/emit.roc "$m/tests/spec/"
    for f in "$spec" "${spec%.scm}.verdict" "$@"; do
      mkdir -p "$m/$(dirname "$f")"
      cp -r "$f" "$m/$f"
    done
    ln -s "$PWD/scripts" "$m/scripts"
    if ! python3 -I - "$m/packages/spec/Native.roc" "$old" "$new" "$count" <<'PY'; then
import sys
p, old, new, count = sys.argv[1], sys.argv[2], sys.argv[3], int(sys.argv[4])
s = open(p).read()
assert s.count(old) == count, "the mutant does not apply: " + old
open(p, "w").write(s.replace(old, new))
PY
      echo "spec-native: the mutant ($what) does not apply (Native.roc changed)" >&2
      fail=1
      return
    fi
    (cd "$m" && SPECS=$spec timeout 300 bash platforms/spec/run.sh "$mroc" "$mzig" "$m/out" >"$m/log" 2>&1)
    if killed=$(grep -m1 '^fail ' "$m/out/$(basename "$spec" .scm).native" 2>/dev/null); then
      echo "spec-native: mutant ($what) killed: $killed"
    else
      cat "$m/log" >&2
      echo "spec-native: the mutant ($what) was not killed at a step" >&2
      fail=1
    fi
  }
  nav_mutant() { native_mutant "$1" "$2" "$3" "$4" "$5" examples/navigation_l3/specs/navigation.scm examples/navigation_l3/app.roc; }
  nav_mutant "back and forward fire no pop" 'nav_fire(moved, "pop\n${nav_at(moved).to_str()}\n${l}")' 'Ok(moved)' 2 mutant-nav-pop
  nav_mutant "replace pushes" '"replace" => { ..st, location: arg, pending:' '"replace" => { ..st, location: arg, back: st.back.append(st.location), forward: [], pending:' 1 mutant-nav-replace
  # WN3 M6: a host with no layout mounts the places [0, 50) when the app sets `initial: 7`:
  # tests/spec/specs/lazy_basic.scm, in a copy of the tree whose TestHost.roc has the mutant, fails
  # at its first count of rows.
  m="$(cd "$out" && pwd)/mutant-lazy-initial"
  rm -rf "$m"
  mkdir -p "$m/platforms" "$m/tests/spec/specs"
  cp -r packages "$m/packages"
  cp -r platforms/web platforms/spec "$m/platforms/"
  cp -r tests/spec/lazy tests/spec/emit.roc "$m/tests/spec/"
  cp tests/spec/specs/lazy_basic.scm tests/spec/specs/lazy_basic.verdict "$m/tests/spec/specs/"
  ln -s "$PWD/scripts" "$m/scripts"
  if ! python3 -I - "$m/packages/core/TestHost.roc" <<'PY'; then
import sys
p = sys.argv[1]
s = open(p).read()
old = "{ start: 0, end: n.initial, pin: 0 }"
assert s.count(old) == 2, "the lazy initial mutant does not apply: " + old
open(p, "w").write(s.replace(old, "{ start: 0, end: 50, pin: 0 }"))
PY
    echo "spec-native: the mutant (a host with no layout ignores initial) does not apply (TestHost.roc changed)" >&2
    fail=1
  else
    (cd "$m" && SPECS=tests/spec/specs/lazy_basic.scm timeout 300 bash platforms/spec/run.sh "$mroc" "$mzig" "$m/out" >"$m/log" 2>&1)
    if killed=$(grep -m1 '^fail ' "$m/out/lazy_basic.native" 2>/dev/null); then
      echo "spec-native: mutant (a host with no layout ignores initial) killed: $killed"
    else
      cat "$m/log" >&2
      echo "spec-native: the mutant (a host with no layout ignores initial) was not killed at a step" >&2
      fail=1
    fi
  fi
  # F5: the stubs of the native runner, in the same copy of the tree: a stub answer that ignores
  # its `:after`, an `expect-request :count` that accepts any number of requests, and a header
  # match that ignores the value; tests/spec/specs/fetch_stub.scm fails at a step.
  stub_mutant() { native_mutant "$1" "$2" "$3" "$4" "$5" tests/spec/specs/fetch_stub.scm tests/spec/fetch_stub.roc; }
  stub_mutant "a stub answers at once, its :after ignored" 'Ok(x) => x.after
			Err(_) => 0' 'Ok(_) => 0
			Err(_) => 0' 1 mutant-stub-after
  stub_mutant "expect-request :count accepts any count" 'expect_true(got == want.count,' 'expect_true(got >= 1,' 1 mutant-stub-count
  stub_mutant "a request header matches on its name only" ' and g.value == h.value))' '))' 1 mutant-stub-header
  # The record mutants (RT1c): react.scm's record with one native cell changed, checked
  # against its native output. "add" is `:at-most calls writes`, "plus" exact.
  # record_case WHAT CHECKPOINT KIND D WANT: the record with D added to that cell must give
  # WANT (pass or fail); D = row: a copy of the cell's row under a checkpoint the spec lacks.
  r=tests/spec/specs/react
  record_case() {
    awk -F'\t' -v OFS='\t' -v cp="$2" -v kind="$3" -v d="$4" '
      !/^#/ && $1 == cp && $2 == kind {
        if (d == "row") { print; $1 = "gone"; print; next }
        $3 = $3 + d
      }
      { print }' "$r.react" >"$out/react.react-case"
    if cmp -s "$r.react" "$out/react.react-case"; then
      echo "spec-native: the record case ($1) does not apply (react.react changed)" >&2
      fail=1
      return
    fi
    if scripts/react.sh check --runner native --output "$out/react.native" --record "$out/react.react-case" "$r.scm" >"$out/react.case.log" 2>&1; then got=pass; else got=fail; fi
    if [ "$got" = "$5" ]; then
      echo "spec-native: record mutant: $1: $got ($(grep -m1 '^react ' "$out/react.case.log"))"
    else
      cat "$out/react.case.log" >&2
      echo "spec-native: record mutant: $1: $got, $5 expected" >&2
      fail=1
    fi
  }
  record_case "an exact count that rose" plus calls -1 fail
  record_case "an exact count that dropped" plus calls 1 fail
  record_case "an at-most count that rose" add calls -1 fail
  record_case "an at-most count that dropped" add calls 1 pass
  record_case "a checkpoint the spec lacks" plus calls row fail
fi
exit $fail
