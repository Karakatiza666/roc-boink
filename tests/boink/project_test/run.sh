#!/usr/bin/env bash
# `boink test` of a project of many apps (web-tooling 3.4.2, WT-M2), on the native host. The
# project is that of ../project_dev/project.sh, with an `expect` in each app and a spec of each.
# | Case    | Run                                  | Want                                                    |
# |---------|--------------------------------------|---------------------------------------------------------|
# | pass    | boink test in the project directory  | exit 0; each app's expect and spec, in list order; the server is checked |
# | broken  | a wrong expectation in shop's spec   | exit 1; admin's specs run still                         |
# | one     | --spec=admin.scm (also by Build.roc) | exit 0; only admin has a spec that matches              |
# | none    | --spec=nothing*                      | exit 2                                                  |
# Usage: run.sh <boink> <roc> <work dir> (scripts/boink-test.sh runs it from the repo root).
set -u
boink=$(cd "$(dirname "$1")" && pwd)/$(basename "$1")
roc=$2 work=$3
case $roc in */*) roc=$(cd "$(dirname "$roc")" && pwd)/$(basename "$roc") ;; esac
here=$(cd "$(dirname "$0")" && pwd)
repo=$(cd "$here/../../.." && pwd)
fail=0
ok() { echo "PASS project_test: $1"; }
bad() { echo "FAIL project_test: $1"; tail -40 "$work/$2.out"; fail=1; }
rm -rf "$work"; mkdir -p "$work"
work=$(cd "$work" && pwd)
proj=$work/proj
. "$here/../project_dev/project.sh"
make_project "$proj" "$repo"
for a in shop:Shop admin:Admin; do
	dir=$proj/${a%:*}
	printf '\nexpect 1 + 1 == 2\n' >> "$dir/app.roc"
	mkdir -p "$dir/specs"
	printf '(test "the %s page"\n  (setup)\n  (steps (expect-text (css "h1") "%s")))\n' "${a%:*}" "${a#*:}" > "$dir/specs/${a%:*}.scm"
done

# run CASE ARGS...: boink test in the project directory; output in $work/CASE.out, exit in $rc.
run() {
	local c=$1
	shift
	(cd "$proj" && timeout 590 "$boink" test --roc="$roc" "$@") > "$work/$c.out" 2>&1
	rc=$?
}
has() { grep -qF -- "$2" "$work/$1.out"; }
line() { grep -nF -- "$2" "$work/$1.out" | head -1 | cut -d: -f1; }

run pass
if [ $rc = 0 ] && has pass "using the project Build.roc" && has pass "specs (native): shop.scm  passed" && has pass "specs (native): admin.scm  passed" &&
	[ "$(grep -c 'passed in' "$work/pass.out")" = 2 ] && [ "$(line pass 'app: shop/app.roc')" -lt "$(line pass 'app: admin/app.roc')" ]; then
	ok "pass: the expects and specs of both apps"
else
	bad "pass: rc $rc" pass
fi

sed -i 's/"Shop"/"Nope"/' "$proj/shop/specs/shop.scm"
run broken
if [ $rc = 1 ] && has broken "specs (native): shop.scm  FAIL" && has broken "specs (native): admin.scm  passed"; then
	ok "broken: a failing app fails the command, and the next one runs"
else
	bad "broken: rc $rc" broken
fi

run one --spec=admin.scm Build.roc
if [ $rc = 0 ] && has one "specs (native): admin.scm  passed" && ! has one "shop.scm"; then
	ok "one: --spec picks across the apps"
else
	bad "one: rc $rc" one
fi

run none --specs-only --spec='nothing*'
if [ $rc = 2 ] && has none "no spec of an app matches --spec=nothing*"; then
	ok "none: exit 2"
else
	bad "none: rc $rc" none
fi
exit $fail
