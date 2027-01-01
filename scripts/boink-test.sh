#!/usr/bin/env bash
# Tests of boink (docs/TEMPLATES_DESIGN.md 8). Usage: boink-test.sh <boink> <roc> [K/N]
# K/N: only every Nth case and example, from the Kth. The cases with a run.sh are slow and have their own count,
# so that each part gets its share of them.
#
# tests/boink/<case>/ holds .boink files (or links to them) and either
#   Foo.roc and Foo.roc.map for each Foo.boink: the output, compared byte for byte
#   (then, with an app.roc, `roc check`, with no warning for a slots* case, comp_static and a warn_clean* case, and `roc test`
#   when it has expects), or
#   messages.txt: boink gives exactly these messages on the (one) .boink, and fails (exit 1)
#   when one is an error (`●`); with warnings (`○`) only, or none (an empty file), it
#   compiles (exit 0), or
#   report.txt: `boink check app.roc` in a copy of the case reports exactly this
#   (roc's errors mapped back to the .boink and .roc files, docs/TEMPLATES_DESIGN.md 5.9),
#   with exit 1, or exit 2 when the report has only warnings.
# A case with routes/ is a route tree (RT3): see the branch below.
# Foo.args, one argument a line, gives `boink emit` and `boink explain` of Foo.boink its flags: a
# route file (`--route=page`, RT2) or a template that uses one (`--route-sibling=...`).
# A case with outputs may also hold Foo.explain.txt or Foo.explain.json: `boink explain`
# of Foo.boink (with --json for the second) gives exactly that (docs/BOINK_WRITES.md W3).
# `boink explain` of every .boink of those cases and of examples/ also checks that the
# scope rules of the language server (zig/boink/src/scope.zig) agree with the generator.
#   run.sh: a script that runs boink itself (`boink dev` with dev_keep/; its start time, dev_start/), given boink,
#   roc and a work directory; exit 0 passes.
# Then `boink check` of each examples/<app>/, examples/macos/<app>/ and examples/android/<app>/ and examples/ios/<app>/ that has .boink
# files, and `roc check` and `roc test` of each examples/macos/<app>/ without them: the
# L3 apps of the macOS platform, whose host does not build on Linux (docs/TEMPLATE_TARGETS.md T12).
# Run from the repo root. Writes only under .tmp/boink-test/.
. "$(dirname "$0")/roc-env.sh"
set -u
boink=$(cd "$(dirname "$1")" && pwd)/$(basename "$1")
roc=$2
part=${3:-1/1}
declare -A taken=([quick]=0 [run]=0)
# Is the next one of this kind (quick or run) in this part?
mine() {
  taken[$1]=$((taken[$1] + 1))
  [ $(((taken[$1] - 1) % ${part#*/})) = $((${part%/*} - 1)) ]
}
# A path to roc holds in the case copies too (report.txt cases run there).
case $roc in */*) roc=$(cd "$(dirname "$roc")" && pwd)/$(basename "$roc") ;; esac
root=$(cd "$(dirname "$0")/.." && pwd)
cd "$root"
work=$root/.tmp/boink-test
rm -rf "$work"
mkdir -p "$work"
export TMPDIR=$root/.tmp/tmp
mkdir -p "$TMPDIR"
fail=0
# The goldens say the release version (gen.version is the .version of build.zig.zon).
if scripts/golden-version.sh --check; then echo "PASS golden header versions"; else echo "FAIL golden header versions"; fail=1; fi
# boink --version and the version of generated files are one text.
if [ "$("$boink" --version)" = "boink $(scripts/zon-version.sh)" ]; then echo "PASS boink --version"; else echo "FAIL boink --version is not boink $(scripts/zon-version.sh)"; fail=1; fi
# The templates of the examples, the tutorial, `boink new`, the editors and tests/release are in the
# new form (SCRIPT_MODULE_DESIGN 6.1). Cases of tests/boink may keep a private alias on purpose.
if out=$("$boink" migrate --check examples templates tutorial editors tests/release 2>&1); then echo "PASS boink migrate --check"; else echo "FAIL boink migrate --check"; printf '%s\n' "$out" | grep -v 'no app.roc here' | head -20; fail=1; fi
# roc check reports errors with exit 0: read its summary. The warning `type shadowed` is allowed
# (scripts/roc-ok.sh): boink writes `Row : Rows.Row` above a module `Rows` with a type `Row`.
roc_check() {
  local out status
  out=$(timeout 300 scripts/roc-ok.sh "$roc" check $ROC_LOWER "$1" 2>&1); status=$?
  if [ $status -eq 0 ] && printf '%s\n' "$out" | grep -qE '^No errors found|^── 0 errors and '; then
    echo "PASS roc check $1"
  else
    echo "FAIL roc check $1"; printf '%s\n' "$out" | head -40; fail=1
  fi
}
# The generated code of a slots* or warn_clean* case has no warning either (JF7 C7: an unused parameter of
# an accessor): roc check exits 0 (2 with warnings only) and its output names none.
roc_check_clean() {
  local out status
  out=$(timeout 300 "$roc" check $ROC_LOWER "$1" 2>&1); status=$?
  if [ $status -eq 0 ] && printf '%s\n' "$out" | grep -q '^No errors found' && ! printf '%s\n' "$out" | grep -qi 'warning'; then
    echo "PASS roc check, no warnings $1"
  else
    echo "FAIL roc check, no warnings $1 (exit $status)"; printf '%s\n' "$out" | head -40; fail=1
  fi
}
# roc test of an app.roc with expects.
roc_test() {
  local out
  grep -q '^expect' "$1" || return 0
  if out=$(timeout 300 scripts/roc-ok.sh "$roc" test $ROC_LOWER "$1" 2>&1) && printf '%s\n' "$out" | grep -q '^All ([0-9]*) tests passed'; then
    echo "PASS roc test $1"
  else
    echo "FAIL roc test $1"; printf '%s\n' "$out" | tail -40; fail=1
  fi
}
for case in tests/boink/*/; do
  if [ -f "$case/run.sh" ]; then mine run; else mine quick; fi || continue
  name=$(basename "$case")
  if [ -f "$case/run.sh" ]; then
    if timeout 900 bash "$case/run.sh" "$boink" "$roc" "$work/$name"; then echo "PASS $name"; else echo "FAIL $name"; fail=1; fi
    continue
  fi
  # A route tree (RT3): `routes/` next to app.roc. `boink emit --app=app.roc --out=...` of
  # `Route`, `Routes` and every route file gives either exactly messages.txt, or the case's
  # Route.roc, Routes.boink, and Foo.roc and Foo.roc.map of each module (then `roc check` and
  # `roc test` of its app.roc, as above). A Build.roc gives the base path (RT16a).
  if [ -d "$case/routes" ]; then
    # The work copy has the sources only: the case's outputs are compared with out/.
    rm -rf "$work/$name"; cp -rL "$case" "$work/$name"; rm -f "$work/$name"/*.roc.map "$work/$name"/Route.roc "$work/$name"/Routes*.roc "$work/$name"/Routes.boink
    mapfile -t rfiles < <(cd "$work/$name" && find routes -name '*.boink' | LC_ALL=C sort)
    emit=(timeout 300 "$boink" emit --app=app.roc --roc="$roc" --out=out Route Routes "${rfiles[@]}")
    if [ -f "$case/messages.txt" ]; then
      got=$(cd "$work/$name" && "${emit[@]}" 2>&1 >/dev/null)
      status=$?
      want=0; grep -q '●' "$case/messages.txt" && want=1
      if [ $status -ne $want ]; then echo "FAIL $name: exit $status, want $want"; printf '%s\n' "$got" | head -20; fail=1; continue; fi
      if ! diff -u <(printf '%s\n' "$(cat "$case/messages.txt")") <(printf '%s\n' "$got") >"$work/$name.diff"; then
        echo "FAIL $name: messages differ"; cat "$work/$name.diff"; fail=1; continue
      fi
      echo "PASS $name"; continue
    fi
    if ! (cd "$work/$name" && "${emit[@]}"); then echo "FAIL $name: boink failed on the route tree"; fail=1; continue; fi
    ok=1
    for f in "$work/$name"/out/*; do
      b=$(basename "$f")
      if [ ! -f "$case/$b" ]; then echo "FAIL $name: boink made $b, which the case has not"; ok=0; fail=1; continue; fi
    done
    for f in "$case"*.roc "$case"*.roc.map "$case"Routes.boink; do
      b=$(basename "$f"); case $b in app.roc | Build.roc) continue ;; esac
      if ! diff -u "$f" "$work/$name/out/$b" >"$work/$name.diff"; then
        echo "FAIL $name: $b differs"; head -60 "$work/$name.diff"; ok=0; fail=1
      fi
    done
    for f in Routes "${rfiles[@]}"; do
      if ! scope=$(cd "$work/$name" && timeout 60 "$boink" explain --app=app.roc --roc="$roc" "$f" 2>&1 >/dev/null); then
        echo "FAIL $name: explain of $f (the scope check)"; printf '%s\n' "$scope" | head -12; ok=0; fail=1
      fi
    done
    [ $ok = 1 ] || continue
    roc_check "$case/app.roc"
    roc_test "$case/app.roc"
    echo "PASS $name"
    continue
  fi
  tpl=$(ls "$case"*.boink 2>/dev/null | head -1)
  if [ -z "$tpl" ]; then echo "FAIL $name: no .boink"; fail=1; continue; fi
  base=$(basename "$tpl" .boink)
  mkdir -p "$work/$name"
  cp -L "$case"*.boink "$work/$name/"
  if [ -f "$case/report.txt" ]; then
    # The copy is as deep as the case, so the app header's paths hold.
    cp -L "$case"* "$work/$name/"
    got=$(cd "$work/$name" && timeout 300 "$boink" check --roc="$roc" app.roc 2>&1)
    status=$?
    # A report of warnings only (a redundant `{:case}`, JF5) fails the build with exit 2.
    want=1; grep -q '✗' "$case/report.txt" || want=2
    if [ $status -ne $want ]; then echo "FAIL $name: exit $status, want $want"; printf '%s\n' "$got" | head -20; fail=1; continue; fi
    if ! diff -u "$case/report.txt" <(printf '%s\n' "$got" | "$root/scripts/drop-repeat.sh") >"$work/$name.diff"; then
      echo "FAIL $name: report differs"; cat "$work/$name.diff"; fail=1; continue
    fi
  elif [ -f "$case/messages.txt" ]; then
    args=(); [ -f "$case/$base.args" ] && mapfile -t args < "$case/$base.args"
    got=$(cd "$work/$name" && timeout 20 "$boink" emit "${args[@]}" "$base.boink" 2>&1 >/dev/null)
    status=$?
    want=0; grep -q '●' "$case/messages.txt" && want=1
    if [ $status -ne $want ]; then echo "FAIL $name: exit $status, want $want"; fail=1; continue; fi
    if ! diff -u <(printf '%s\n' "$(cat "$case/messages.txt")") <(printf '%s\n' "$got") >"$work/$name.diff"; then
      echo "FAIL $name: messages differ"; cat "$work/$name.diff"; fail=1; continue
    fi
  else
    ok=1
    for one in "$case"*.boink; do
      b=$(basename "$one" .boink)
      args=(); [ -f "$case/$b.args" ] && mapfile -t args < "$case/$b.args"
      if ! (cd "$work/$name" && timeout 20 "$boink" emit "${args[@]}" --out=. "$b.boink"); then echo "FAIL $name: boink failed on $b.boink"; ok=0; fail=1; continue; fi
      for f in "$b.roc" "$b.roc.map"; do
        if ! diff -u "$case/$f" "$work/$name/$f" >"$work/$name.diff"; then
          echo "FAIL $name: $f differs"; head -60 "$work/$name.diff"; ok=0; fail=1
        fi
      done
      if ! scope=$(cd "$work/$name" && timeout 20 "$boink" explain "${args[@]}" "$b.boink" 2>&1 >/dev/null); then
        echo "FAIL $name: explain of $b.boink (the scope check)"; printf '%s\n' "$scope" | head -12; ok=0; fail=1
      fi
      for kind in txt json; do
        [ -f "$case/$b.explain.$kind" ] || continue
        flag=; [ $kind = json ] && flag=--json
        if ! (cd "$work/$name" && timeout 20 "$boink" explain $flag "${args[@]}" "$b.boink") | diff -u "$case/$b.explain.$kind" - >"$work/$name.explain.diff"; then
          echo "FAIL $name: $b.explain.$kind differs"; head -40 "$work/$name.explain.diff"; ok=0; fail=1
        fi
      done
    done
    [ $ok = 1 ] || continue
    # A case with an app.roc: the checked-in output compiles, and its expects pass.
    if [ -f "$case/app.roc" ]; then
      case $name in slots*|comp_static|warn_clean*) roc_check_clean "$case/app.roc" ;; *) roc_check "$case/app.roc" ;; esac
      roc_test "$case/app.roc"
    fi
  fi
  echo "PASS $name"
done
# The .boink examples compile: boink check stages each app and runs roc check on it.
for dir in examples/*/ examples/macos/*/ examples/android/*/ examples/ios/*/; do
  # A platform folder (examples/android/, examples/macos/) is no app: it has no app.roc.
  [ -f "${dir}app.roc" ] || continue
  mine quick || continue
  # A routed example (a routes/ tree, RT3): `boink test` runs its app's expects and the
  # round trips boink writes into its Route.roc. `--no-specs`: the specs of examples/ name their
  # app with a path from the repo root, and spec-native runs them.
  if [ -d "${dir}routes" ]; then
    out=$(timeout 300 "$boink" test --no-specs --roc="$roc" "${dir}app.roc" 2>&1)
    if [ $? -eq 0 ]; then
      echo "PASS boink test ${dir}app.roc"
    else
      echo "FAIL boink test ${dir}app.roc"; printf '%s\n' "$out" | tail -40; fail=1
    fi
    continue
  fi
  if ! compgen -G "$dir*.boink" >/dev/null; then
    case $dir in examples/macos/*/) roc_check "${dir}app.roc"; roc_test "${dir}app.roc" ;; esac
    continue
  fi
  # An app whose header names released roc-boink bundles (examples/mandelbrot) builds against that
  # release, not this tree; spec-web-gpu checks it on this tree through scripts/source-deps.sh.
  if sed -n '1,/^}/p' "${dir}app.roc" | grep -q 'github\.com/Karakatiza666/roc-boink/releases/download/'; then
    echo "SKIP boink check ${dir}app.roc (names released bundles; spec-web-gpu checks it on this tree)"
    continue
  fi
  for f in "$dir"*.boink; do
    if ! scope=$(cd "$dir" && timeout 20 "$boink" explain "$(basename "$f")" 2>&1 >/dev/null); then
      echo "FAIL explain of $f (the scope check)"; printf '%s\n' "$scope" | head -12; fail=1
    fi
  done
  out=$(timeout 300 "$boink" check --roc="$roc" "${dir}app.roc" 2>&1)
  if printf '%s\n' "$out" | grep -q '^No errors found'; then
    echo "PASS boink check ${dir}app.roc"
  else
    echo "FAIL boink check ${dir}app.roc"; printf '%s\n' "$out" | head -40; fail=1
  fi
done
exit $fail
