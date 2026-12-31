#!/usr/bin/env bash
# `boink test` on the native host (zig/boink/src/spectest.zig): the web template of `boink new`
# (paths into this checkout) with an `expect` and specs/counter.scm.
# | Case     | Run                                   | Want                                                   |
# |----------|---------------------------------------|--------------------------------------------------------|
# | pass     | boink test                            | exit 0; the expect ran; counter.scm passed, no golden  |
# | other    | --specs-only, other.scm names app.roc | the author path rule: its app is the app directory's    |
# | broken   | a wrong expectation in a spec         | exit 1; the fail line                                  |
# | bless    | --bless --spec=counter.scm            | exit 0; counter.verdict is the runner's lines          |
# | golden   | boink test with a changed golden      | exit 1; the lines differ from counter.verdict          |
# | expects  | a failing expect                      | exit 1; no spec runs                                   |
# | host     | --host=ios                            | exit 2 with the reason                                 |
# Usage: run.sh <boink> <roc> <work dir> (from the repo root).
set -u
boink=$1 roc=$2 work=$3
here=$(cd "$(dirname "$0")" && pwd)
root=$(cd "$here/../../.." && pwd)
case $boink in /*) ;; *) boink=$PWD/$boink ;; esac
case $roc in */*) roc=$(cd "$(dirname "$roc")" && pwd)/$(basename "$roc") ;; esac
fail=0
ok() { echo "PASS test_native: $1"; }
bad() { echo "FAIL test_native: $1"; fail=1; }
rm -rf "$work"
mkdir -p "$work"
work=$(cd "$work" && pwd)
project=$work/app
app=$project/src
rel=$(python3 -I -c 'import os, sys; print(os.path.relpath(sys.argv[1], sys.argv[2]))' "$root" "$app")
printf 'roc-boink-web %s\nroc-boink-core %s\nroc-boink-html %s\n' "$rel/platforms/web/main.roc" "$rel/packages/core/main.roc" "$rel/packages/html/main.roc" >"$work/urls.txt"
timeout 60 "$boink" new "$project" --urls="$work/urls.txt" >"$work/new.log" 2>&1 || { cat "$work/new.log"; bad "boink new"; exit 1; }
printf '\nexpect 1 + 1 == 2\n' >>"$app/app.roc"
cat >"$app/specs/counter.scm" <<'SCM'
; The counter of the web template: two clicks up, one down.
(test "counter goes up and down"
  (setup)
  (steps
    (click (role button :name "+"))
    (click (role button :name "+"))
    (expect-text (css "b") "2")
    (click (role button :name "-"))
    (expect-text (css "b") "1")))
SCM
cat >"$app/specs/other.scm" <<'SCM'
(test "the app of the author path rule"
  (setup (app "app.roc"))
  (steps (expect-text (css "b") "0")))
SCM

# boink_test NAME ARGS...: boink test in the app directory; output in $work/NAME.out, exit in $rc.
boink_test() {
	local name=$1
	shift
	(cd "$app" && timeout 590 "$boink" test --roc="$roc" "$@") >"$work/$name.out" 2>&1
	rc=$?
}
has() { grep -qF -- "$2" "$work/$1.out"; }
show() { tail -30 "$work/$1.out"; }

boink_test pass
if [ $rc = 0 ] && has pass "passed" && has pass "specs (native): counter.scm  passed 5 of 5" && has pass "specs (native): 2 of 2 passed" && [ ! -e "$app/specs/counter.verdict" ]; then
	ok "pass: the expect and both specs pass, no golden written"
else
	show pass
	bad "pass: rc $rc"
fi

boink_test other --specs-only --spec='oth*'
if [ $rc = 0 ] && has other "specs (native): other.scm  passed 1 of 1" && has other "1 of 1 passed" && ! has other "counter.scm"; then
	ok "other: --spec picks other.scm; its (app \"app.roc\") is the app directory's"
else
	show other
	bad "other: rc $rc"
fi

sed -i 's/(expect-text (css "b") "1")/(expect-text (css "b") "7")/' "$app/specs/counter.scm"
boink_test broken --specs-only
if [ $rc = 1 ] && has broken 'fail 5 expect-text css "b" "7"' && has broken "specs (native): counter.scm  FAIL" && has broken "1 of 2 passed"; then
	ok "broken: a wrong expectation fails with exit 1"
else
	show broken
	bad "broken: rc $rc"
fi
sed -i 's/(expect-text (css "b") "7")/(expect-text (css "b") "1")/' "$app/specs/counter.scm"

boink_test bless --specs-only --bless --spec=counter.scm
want='test "counter goes up and down"
ok 1 click role button "+"
ok 2 click role button "+"
ok 3 expect-text css "b" "2"
ok 4 click role button "-"
ok 5 expect-text css "b" "1"
passed 5 of 5'
if [ $rc = 0 ] && [ "$(cat "$app/specs/counter.verdict" 2>/dev/null)" = "$want" ] && has bless "wrote counter.verdict" && [ ! -e "$app/specs/other.verdict" ]; then
	ok "bless: counter.verdict holds the runner's lines"
else
	show bless
	cat "$app/specs/counter.verdict" 2>/dev/null
	bad "bless: rc $rc"
fi

sed -i 's/^ok 3 expect-text css "b" "2"$/ok 3 expect-text css "b" "3"/' "$app/specs/counter.verdict"
boink_test golden --specs-only --spec=counter.scm
if [ $rc = 1 ] && has golden "the lines differ from counter.verdict" && has golden 'line 4 -ok 3 expect-text css "b" "3"'; then
	ok "golden: a changed golden line fails"
else
	show golden
	bad "golden: rc $rc"
fi

sed -i 's/^expect 1 + 1 == 2$/expect 1 + 1 == 3/' "$app/app.roc"
boink_test expects
if [ $rc = 1 ] && ! has expects "specs (native)"; then
	ok "expects: a failing expect stops before the specs"
else
	show expects
	bad "expects: rc $rc"
fi

boink_test host --host=ios
if [ $rc = 2 ] && has host "there is no spec host for ios yet"; then
	ok "host: --host=ios exits 2 with the reason"
else
	show host
	bad "host: rc $rc"
fi
exit $fail
