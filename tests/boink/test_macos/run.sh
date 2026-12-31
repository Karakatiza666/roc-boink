#!/usr/bin/env bash
# `boink test --host=macos` (zig/boink/src/spectest.zig): the macos project of `boink new` on the
# platforms of this checkout, with an `expect` and specs/, run on the Linux test host of the macOS
# platform. The Swift test host of a Mac is checked by the macOS CI.
# | Case    | Run                                          | Want                                                  |
# |---------|----------------------------------------------|-------------------------------------------------------|
# | pass    | boink test --host=macos                      | exit 0; the expect ran; the spec of `boink new`, one  |
# |         |                                              | that names app.roc and one for web only (skip) pass   |
# | broken  | a wrong expectation in a spec                | exit 1; the fail line                                 |
# | refused | a step that macOS has not                    | exit 1; the refusal, no build of the app for it       |
# | bless   | --bless of a passing and a refused spec      | exit 0; NAME.verdict, NAME.macos.verdict              |
# | golden  | again with those goldens, then a changed one | exit 0, then exit 1; the lines differ                 |
# | web     | a web app under test                         | exit 1; it is not on the macOS platform               |
# | native  | boink test --host=native of the project      | exit 1; names --host=macos                            |
# | default | plain `boink test` in a new macOS project    | exit 0; its spec runs on the macOS host (DECISIONS #31) |
# Usage: run.sh <boink> <roc> <work dir> (from the repo root). Builds the test host with zig.
set -u
boink=$1 roc=$2 work=$3
here=$(cd "$(dirname "$0")" && pwd)
root=$(cd "$here/../../.." && pwd)
case $boink in /*) ;; *) boink=$PWD/$boink ;; esac
case $roc in */*) roc=$(cd "$(dirname "$roc")" && pwd)/$(basename "$roc") ;; esac
fail=0
ok() { echo "PASS test_macos: $1"; }
bad() { echo "FAIL test_macos: $1"; fail=1; }
rm -rf "$work"
mkdir -p "$work"
work=$(cd "$work" && pwd)
project=$work/app
app=$project/src
rel=$(python3 -I -c 'import os, sys; print(os.path.relpath(sys.argv[1], sys.argv[2]))' "$root" "$app")
printf '{"files": [{"name": "roc-boink-macos", "url": "%s"}, {"name": "roc-boink-core", "url": "%s"}, {"name": "roc-boink-appkit", "url": "%s"}]}\n' \
	"$rel/platforms/macos/main.roc" "$rel/packages/core/main.roc" "$rel/packages/macos/main.roc" >"$work/local.json"
"$boink" new "$project" --platform=macos --urls="$work/local.json" >"$work/new.out" 2>&1 || { cat "$work/new.out"; bad "boink new"; exit 1; }
printf '\nexpect 1 + 1 == 2\n' >>"$app/app.roc"

cat >"$app/specs/named.scm" <<'SCM'
(test "the app of the macos vocabulary, from the app directory"
  (setup (app "app.roc" macos))
  (steps (expect-visible (text "0"))))
SCM
cat >"$app/specs/webonly.scm" <<'SCM'
(test "for the web only"
  (setup (hosts web))
  (steps (expect-visible (text "nothing"))))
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

boink_test pass --host=macos
if [ $rc = 0 ] && has pass "tests passed" && has pass "specs (macos): counter.scm  passed 6 of 6" && has pass "specs (macos): named.scm  passed 1 of 1" && has pass 'webonly.scm  skip "for the web only" only web' && has pass "specs (macos): 3 of 3 passed" && [ ! -e "$app/specs/counter.verdict" ]; then
	ok "pass: the expect and three specs"
else
	show pass
	bad "pass: rc $rc"
fi

sed 's/(expect-visible (text "1"))/(expect-visible (text "7"))/' "$app/specs/counter.scm" >"$app/specs/broken.scm"
boink_test broken --host=macos --specs-only --spec=broken.scm
if [ $rc = 1 ] && has broken 'fail 6 expect-visible text "7"' && has broken "broken.scm  FAIL" && has broken "0 of 1 passed"; then
	ok "broken: a wrong expectation fails with exit 1"
else
	show broken
	bad "broken: rc $rc"
fi
rm "$app/specs/broken.scm"

cat >"$app/specs/served.scm" <<'SCM'
(test "a check of a served page"
  (setup)
  (steps (expect-hydrated)))
SCM
boink_test refused --host=macos --specs-only --spec=served.scm
if [ $rc = 1 ] && has refused "does not run on macos" && has refused "0 of 1 passed" && ! has refused "building the macos spec host"; then
	ok "refused: the refusal fails, with no build"
else
	show refused
	bad "refused: rc $rc"
fi

boink_test bless --host=macos --specs-only --bless --spec=counter.scm
rc1=$rc
boink_test bless2 --host=macos --specs-only --bless --spec=served.scm
if [ $rc1 = 0 ] && [ $rc = 0 ] && [ -f "$app/specs/counter.verdict" ] && grep -q "does not run on macos" "$app/specs/served.macos.verdict" && [ ! -e "$app/specs/served.verdict" ]; then
	ok "bless: counter.verdict and served.macos.verdict"
else
	show bless
	show bless2
	ls "$app/specs"
	bad "bless: rc $rc1 $rc"
fi

boink_test golden --host=macos --specs-only
rc1=$rc
sed -i 's/^ok 1 /fail 1 /' "$app/specs/counter.verdict"
boink_test changed --host=macos --specs-only --spec=counter.scm
if [ $rc1 = 0 ] && has golden "(as counter.verdict)" && has golden "4 of 4 passed" && [ $rc = 1 ] && has changed "the lines differ from counter.verdict"; then
	ok "golden: the goldens hold; a changed line fails"
else
	show golden
	show changed
	bad "golden: rc $rc1 $rc"
fi
rm "$app/specs"/*.verdict "$app/specs/served.scm"

printf 'app [Model, main] {\n\tpf: platform "%s/platforms/web/main.roc",\n}\n' "$rel" >"$app/web.roc"
boink_test web --host=macos --specs-only --spec=counter.scm web.roc
if [ $rc = 1 ] && has web "web.roc is not on the macOS platform" && has web "not run: its app"; then
	ok "web: a web app does not run on the macOS host"
else
	show web
	bad "web: rc $rc"
fi

boink_test native --host=native --specs-only --spec=counter.scm
if [ $rc = 1 ] && has native "run --host=macos"; then
	ok "native: a macOS app names --host=macos"
else
	show native
	bad "native: rc $rc"
fi

# A new project of `boink new --platform=macos`: `boink test` with no option takes the macOS host.
fresh=$work/fresh
frel=$(python3 -I -c 'import os, sys; print(os.path.relpath(sys.argv[1], sys.argv[2]))' "$root" "$fresh/src")
printf '{"files": [{"name": "roc-boink-macos", "url": "%s"}, {"name": "roc-boink-core", "url": "%s"}, {"name": "roc-boink-appkit", "url": "%s"}]}\n' \
	"$frel/platforms/macos/main.roc" "$frel/packages/core/main.roc" "$frel/packages/macos/main.roc" >"$work/fresh.json"
"$boink" new "$fresh" --platform=macos --urls="$work/fresh.json" >"$work/new.out" 2>&1 || { cat "$work/new.out"; bad "boink new --platform=macos"; }
(cd "$fresh" && timeout 590 "$boink" test --roc="$roc") >"$work/default.out" 2>&1
rc=$?
if [ $rc = 0 ] && has default "specs (macos): counter.scm  passed" && has default "specs (macos): 1 of 1 passed"; then
	ok "default: plain boink test of a new macOS project passes on the macOS host"
else
	show default
	bad "default: rc $rc"
fi
exit $fail
