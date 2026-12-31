#!/usr/bin/env bash
# `boink test --host=dvui` (zig/boink/src/spectest.zig): a copy of examples/dvui/counter with an
# `expect` and specs/, run with no window on the DVUI spec driver of this checkout.
# | Case    | Run                                          | Want                                                  |
# |---------|----------------------------------------------|-------------------------------------------------------|
# | pass    | boink test --host=dvui                       | exit 0; the expect ran; a spec with no (app ...), one |
# |         |                                              | that names app.roc and one for web only (skip) pass   |
# | broken  | a wrong expectation in a spec                | exit 1; the fail line                                 |
# | refused | a step that DVUI has not                     | exit 1; the refusal, no build of the app for it       |
# | bless   | --bless of a passing and a refused spec      | exit 0; NAME.verdict, NAME.dvui.verdict               |
# | golden  | again with those goldens, then a changed one | exit 0, then exit 1; the lines differ                 |
# | web     | a web app under test                         | exit 1; it is not on the DVUI platform                |
# | default | plain `boink test` in a new DVUI project     | exit 0; its spec runs on the DVUI host (DECISIONS #31) |
# | routed  | the same, `boink new --routes --platform=dvui` | exit 0                                              |
# Usage: run.sh <boink> <roc> <work dir> (from the repo root). Builds the spec host with zig.
set -u
boink=$1 roc=$2 work=$3
here=$(cd "$(dirname "$0")" && pwd)
root=$(cd "$here/../../.." && pwd)
case $boink in /*) ;; *) boink=$PWD/$boink ;; esac
case $roc in */*) roc=$(cd "$(dirname "$roc")" && pwd)/$(basename "$roc") ;; esac
unset DISPLAY WAYLAND_DISPLAY
fail=0
ok() { echo "PASS test_dvui: $1"; }
bad() { echo "FAIL test_dvui: $1"; fail=1; }
rm -rf "$work"
mkdir -p "$work"
work=$(cd "$work" && pwd)
app=$work/app
mkdir -p "$app/specs"
rel=$(python3 -I -c 'import os, sys; print(os.path.relpath(sys.argv[1], sys.argv[2]))' "$root" "$app")
cp "$root/examples/dvui/counter/Counter.boink" "$app/"
sed "s#\"\.\./\.\./\.\./#\"$rel/#" "$root/examples/dvui/counter/app.roc" >"$app/app.roc"
printf '\nexpect 1 + 1 == 2\n' >>"$app/app.roc"

cat >"$app/specs/counter.scm" <<'SCM'
(test "two clicks up, one down"
  (setup)
  (steps
    (click (css "button#inc"))
    (click (css "button#inc"))
    (expect-text (css "label") "2")
    (click (css "button#dec"))
    (expect-text (css "label") "1")))
SCM
cat >"$app/specs/named.scm" <<'SCM'
(test "the app of the dvui vocabulary, from the app directory"
  (setup (app "app.roc" dvui))
  (steps (expect-text (css "label") "0")))
SCM
cat >"$app/specs/webonly.scm" <<'SCM'
(test "for the web only"
  (setup (hosts web))
  (steps (expect-text (css "label") "nothing")))
SCM

# boink_test NAME ARGS...: boink test in the app directory; output in $work/NAME.out, exit in $rc.
boink_test() {
	local name=$1
	shift
	(cd "$app" && timeout 590 "$boink" test --host=dvui --roc="$roc" "$@") >"$work/$name.out" 2>&1
	rc=$?
}
has() { grep -qF -- "$2" "$work/$1.out"; }
show() { tail -30 "$work/$1.out"; }

boink_test pass
if [ $rc = 0 ] && has pass "tests passed" && has pass "specs (dvui): counter.scm  passed 5 of 5" && has pass "specs (dvui): named.scm  passed 1 of 1" && has pass 'webonly.scm  skip "for the web only" only web' && has pass "specs (dvui): 3 of 3 passed" && [ ! -e "$app/specs/counter.verdict" ]; then
	ok "pass: the expect and three specs"
else
	show pass
	bad "pass: rc $rc"
fi

sed 's/(expect-text (css "label") "1")/(expect-text (css "label") "7")/' "$app/specs/counter.scm" >"$app/specs/broken.scm"
boink_test broken --specs-only --spec=broken.scm
if [ $rc = 1 ] && has broken 'fail 5 expect-text css "label" "7"' && has broken "broken.scm  FAIL" && has broken "0 of 1 passed"; then
	ok "broken: a wrong expectation fails with exit 1"
else
	show broken
	bad "broken: rc $rc"
fi
rm "$app/specs/broken.scm"

cat >"$app/specs/ports.scm" <<'SCM'
(test "ports"
  (setup)
  (steps (expect-port-sent "p" 1 "v")))
SCM
boink_test refused --specs-only --spec=ports.scm
if [ $rc = 1 ] && has refused "expect-port-sent does not run on dvui" && has refused "0 of 1 passed" && ! has refused "building the dvui spec host"; then
	ok "refused: the refusal fails, with no build"
else
	show refused
	bad "refused: rc $rc"
fi

boink_test bless --specs-only --bless --spec='counter.scm'
rc1=$rc
boink_test bless2 --specs-only --bless --spec=ports.scm
want='test "two clicks up, one down"
ok 1 click css "button#inc"
ok 2 click css "button#inc"
ok 3 expect-text css "label" "2"
ok 4 click css "button#dec"
ok 5 expect-text css "label" "1"
passed 5 of 5'
if [ $rc1 = 0 ] && [ $rc = 0 ] && [ "$(cat "$app/specs/counter.verdict" 2>/dev/null)" = "$want" ] && grep -q "does not run on dvui" "$app/specs/ports.dvui.verdict" && [ ! -e "$app/specs/ports.verdict" ]; then
	ok "bless: counter.verdict and ports.dvui.verdict"
else
	show bless
	show bless2
	ls "$app/specs"
	cat "$app/specs/counter.verdict" 2>/dev/null
	bad "bless: rc $rc1 $rc"
fi

boink_test golden --specs-only
rc1=$rc
sed -i 's/^ok 3 expect-text css "label" "2"$/ok 3 expect-text css "label" "3"/' "$app/specs/counter.verdict"
boink_test changed --specs-only --spec=counter.scm
if [ $rc1 = 0 ] && has golden "counter.scm  passed 5 of 5 (as counter.verdict)" && has golden "4 of 4 passed" && [ $rc = 1 ] && has changed "the lines differ from counter.verdict"; then
	ok "golden: the goldens hold; a changed line fails"
else
	show golden
	show changed
	bad "golden: rc $rc1 $rc"
fi
rm "$app/specs"/*.verdict "$app/specs/ports.scm"

printf 'app [Model, main] {\n\tpf: platform "%s/platforms/web/main.roc",\n}\n' "$rel" >"$app/web.roc"
boink_test web --specs-only --spec=counter.scm web.roc
if [ $rc = 1 ] && has web "web.roc is not on the DVUI platform" && has web "not run: its app"; then
	ok "web: a web app does not run on the DVUI host"
else
	show web
	bad "web: rc $rc"
fi

# A new project of `boink new --platform=dvui`: `boink test` with no option takes the DVUI host.
fresh=$work/fresh
frel=$(python3 -I -c 'import os, sys; print(os.path.relpath(sys.argv[1], sys.argv[2]))' "$root" "$fresh/src")
printf 'roc-boink-dvui-platform %s\nroc-boink-dvui %s\nroc-boink-core %s\n' "$frel/platforms/dvui/main.roc" "$frel/packages/dvui/main.roc" "$frel/packages/core/main.roc" >"$work/urls.txt"
"$boink" new "$fresh" --platform=dvui --urls="$work/urls.txt" >"$work/new.out" 2>&1 || { cat "$work/new.out"; bad "boink new --platform=dvui"; }
(cd "$fresh" && timeout 590 "$boink" test --roc="$roc") >"$work/default.out" 2>&1
rc=$?
if [ $rc = 0 ] && has default "specs (dvui): counter.scm  passed 6 of 6" && has default "specs (dvui): 1 of 1 passed"; then
	ok "default: plain boink test of a new DVUI project passes on the DVUI host"
else
	show default
	bad "default: rc $rc"
fi
routed=$work/routed
"$boink" new "$routed" --routes --platform=dvui --urls="$work/urls.txt" >"$work/new.out" 2>&1 || { cat "$work/new.out"; bad "boink new --routes --platform=dvui"; }
(cd "$routed" && timeout 590 "$boink" test --roc="$roc") >"$work/routed.out" 2>&1
rc=$?
if [ $rc = 0 ] && has routed "specs (dvui): routes.scm  passed 3 of 3"; then
	ok "routed: plain boink test of a new routed DVUI project passes"
else
	show routed
	bad "routed: rc $rc"
fi
exit $fail
