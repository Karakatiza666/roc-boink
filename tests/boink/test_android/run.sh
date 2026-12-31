#!/usr/bin/env bash
# `boink test --host=android` (zig/boink/src/spectest.zig): the android project of `boink new` on
# the platforms of this checkout, with an `expect` and specs/, run on the Linux test host of the
# Android platform (`zig build android-linux`).
# | Case    | Run                                          | Want                                                   |
# |---------|----------------------------------------------|--------------------------------------------------------|
# | default | plain `boink test` in the new project        | exit 0; the expect ran; its counter.scm, one that names |
# |         |                                              | app.roc android, one `only android`, one for web only   |
# |         |                                              | (skip) pass on the Android host (DECISIONS #31)         |
# | broken  | a wrong expectation in a spec                | exit 1; the fail line                                  |
# | refused | a touch step, which this host has not        | exit 1; the refusal, no build of the app for it        |
# | web     | a web app under test                         | exit 1; it is not on the Android platform              |
# | native  | boink test --host=native of the project      | exit 1; names --host=android                           |
# | ios     | boink test --host=ios                        | exit 2; no spec host for ios                           |
# Usage: run.sh <boink> <roc> <work dir> (from the repo root). Builds the test host with zig.
set -u
boink=$1 roc=$2 work=$3
here=$(cd "$(dirname "$0")" && pwd)
root=$(cd "$here/../../.." && pwd)
case $boink in /*) ;; *) boink=$PWD/$boink ;; esac
case $roc in */*) roc=$(cd "$(dirname "$roc")" && pwd)/$(basename "$roc") ;; esac
fail=0
ok() { echo "PASS test_android: $1"; }
bad() { echo "FAIL test_android: $1"; fail=1; }
rm -rf "$work"
mkdir -p "$work"
work=$(cd "$work" && pwd)
project=$work/app
app=$project/src
rel=$(python3 -I -c 'import os, sys; print(os.path.relpath(sys.argv[1], sys.argv[2]))' "$root" "$app")
printf '{"files": [{"name": "roc-boink-android", "url": "%s"}, {"name": "roc-boink-core", "url": "%s"}, {"name": "roc-boink-mobile", "url": "%s"}]}\n' \
	"$rel/platforms/android/main.roc" "$rel/packages/core/main.roc" "$rel/packages/mobile/main.roc" >"$work/local.json"
"$boink" new "$project" --platform=android --urls="$work/local.json" >"$work/new.out" 2>&1 || { cat "$work/new.out"; bad "boink new"; exit 1; }
printf '\nexpect 1 + 1 == 2\n' >>"$app/app.roc"

cat >"$app/specs/named.scm" <<'SCM'
(test "the app of the android vocabulary, from the app directory"
  (setup (app "app.roc" android))
  (steps (expect-visible (text "0"))))
SCM
cat >"$app/specs/own.scm" <<'SCM'
(test "a step for the Android host only"
  (setup)
  (steps
    (click (role button :name "+"))
    (only android (expect-text (css "text") "1"))))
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

boink_test default
if [ $rc = 0 ] && has default "tests passed" && has default "specs (android): counter.scm  passed 6 of 6" && has default "specs (android): named.scm  passed 1 of 1" && has default "specs (android): own.scm  passed 2 of 2" && has default 'webonly.scm  skip "for the web only" only web' && has default "specs (android): 4 of 4 passed"; then
	ok "default: plain boink test runs the expect and four specs on the Android host"
else
	show default
	bad "default: rc $rc"
fi

sed 's/(expect-visible (text "1"))/(expect-visible (text "7"))/' "$app/specs/counter.scm" >"$app/specs/broken.scm"
boink_test broken --host=android --specs-only --spec=broken.scm
if [ $rc = 1 ] && has broken 'fail 6 expect-visible text "7"' && has broken "broken.scm  FAIL" && has broken "0 of 1 passed"; then
	ok "broken: a wrong expectation fails with exit 1"
else
	show broken
	bad "broken: rc $rc"
fi
rm "$app/specs/broken.scm"

cat >"$app/specs/touch.scm" <<'SCM'
(test "a finger"
  (setup)
  (steps (click (role button :name "+") :kind touch)))
SCM
rm -rf "$app/.boink/test/android"
boink_test refused --specs-only --spec=touch.scm
if [ $rc = 1 ] && has refused "does not run on android" && has refused "0 of 1 passed" && ! has refused "building the android spec host"; then
	ok "refused: the refusal fails, with no build"
else
	show refused
	bad "refused: rc $rc"
fi
rm "$app/specs/touch.scm"

printf 'app [Model, main] {\n\tpf: platform "%s/platforms/web/main.roc",\n}\n' "$rel" >"$app/web.roc"
boink_test web --host=android --specs-only --spec=counter.scm web.roc
if [ $rc = 1 ] && has web "web.roc is not on the Android platform" && has web "not run: its app"; then
	ok "web: a web app does not run on the Android host"
else
	show web
	bad "web: rc $rc"
fi
rm "$app/web.roc"

boink_test native --host=native --specs-only --spec=counter.scm
if [ $rc = 1 ] && has native "run --host=android"; then
	ok "native: an Android app names --host=android"
else
	show native
	bad "native: rc $rc"
fi

boink_test ios --host=ios --specs-only
if [ $rc = 2 ] && has ios "no spec host for ios"; then
	ok "ios: refused with exit 2"
else
	show ios
	bad "ios: rc $rc"
fi
exit $fail
