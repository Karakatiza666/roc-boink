#!/usr/bin/env bash
# `boink test --host=blitz` (zig/boink/src/spectest.zig): a copy of examples/blitz/todomvc with
# specs/, run with no window on the Blitz spec driver of this checkout; then the web template of
# `boink new`, whose app the Blitz host runs too.
# | Case    | Run                                           | Want                                              |
# |---------|-----------------------------------------------|---------------------------------------------------|
# | pass    | boink test --host=blitz --specs-only          | exit 0; a spec with no (app ...) and one for web  |
# |         |                                               | only (skip) pass                                  |
# | broken  | a wrong expectation in a spec                 | exit 1; the fail line                             |
# | refused | a step that Blitz has not                     | exit 1; the refusal, no build of the app for it   |
# | web     | the web template, --host=blitz                | exit 0; its spec passes on the Blitz host         |
# | dvui    | a DVUI app under test                         | exit 1; it is not on the web or Blitz platform    |
# Usage: run.sh <boink> <roc> <work dir> (from the repo root). Needs cargo (scripts/blitz.sh
# spec-host builds the host).
set -u
boink=$1 roc=$2 work=$3
here=$(cd "$(dirname "$0")" && pwd)
root=$(cd "$here/../../.." && pwd)
case $boink in /*) ;; *) boink=$PWD/$boink ;; esac
case $roc in */*) roc=$(cd "$(dirname "$roc")" && pwd)/$(basename "$roc") ;; esac
unset DISPLAY WAYLAND_DISPLAY
fail=0
ok() { echo "PASS test_blitz: $1"; }
bad() { echo "FAIL test_blitz: $1"; fail=1; }
rm -rf "$work"
mkdir -p "$work"
work=$(cd "$work" && pwd)
app=$work/app
mkdir -p "$app/specs"
rel=$(python3 -I -c 'import os, sys; print(os.path.relpath(sys.argv[1], sys.argv[2]))' "$root" "$app")
cp "$root/examples/blitz/todomvc/TodoMvc.boink" "$app/"
sed "s#\"\.\./\.\./\.\./#\"$rel/#" "$root/examples/blitz/todomvc/app.roc" >"$app/app.roc"

cat >"$app/specs/add.scm" <<'SCM'
(test "add a todo"
  (setup)
  (steps
    (fill (css "input.new-todo") "milk")
    (press (css "input.new-todo") "Enter")
    (expect-count (css "ul.todo-list li") 1)
    (expect-text (css "ul.todo-list label") "milk")))
SCM
cat >"$app/specs/webonly.scm" <<'SCM'
(test "for the web only"
  (setup (hosts web))
  (steps (expect-text (css "h1") "nothing")))
SCM

# boink_test DIR NAME ARGS...: boink test in DIR; output in $work/NAME.out, exit in $rc.
boink_test() {
	local dir=$1 name=$2
	shift 2
	(cd "$dir" && timeout 3600 "$boink" test --host=blitz --specs-only --roc="$roc" "$@") >"$work/$name.out" 2>&1
	rc=$?
}
has() { grep -qF -- "$2" "$work/$1.out"; }
show() { tail -30 "$work/$1.out"; }

boink_test "$app" pass
if [ $rc = 0 ] && has pass "specs (blitz): add.scm  passed 4 of 4" && has pass 'webonly.scm  skip "for the web only" only web' && has pass "specs (blitz): 2 of 2 passed"; then
	ok "pass: a spec and a skip"
else
	show pass
	bad "pass: rc $rc"
fi

sed 's/"milk")))$/"bread")))/' "$app/specs/add.scm" >"$app/specs/broken.scm"
boink_test "$app" broken --spec=broken.scm
if [ $rc = 1 ] && has broken 'fail 4 expect-text css "ul.todo-list label" "bread"' && has broken "0 of 1 passed"; then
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
boink_test "$app" refused --spec=ports.scm
if [ $rc = 1 ] && has refused "expect-port-sent does not run on blitz" && ! has refused "building the blitz spec host"; then
	ok "refused: the refusal fails, with no build"
else
	show refused
	bad "refused: rc $rc"
fi
rm "$app/specs/ports.scm"

web=$work/web
webrel=$(python3 -I -c 'import os, sys; print(os.path.relpath(sys.argv[1], sys.argv[2]))' "$root" "$web")
printf 'roc-boink-web %s\nroc-boink-core %s\nroc-boink-html %s\n' "$webrel/platforms/web/main.roc" "$webrel/packages/core/main.roc" "$webrel/packages/html/main.roc" >"$work/urls.txt"
timeout 60 "$boink" new "$web" --urls="$work/urls.txt" >"$work/new.log" 2>&1 || { cat "$work/new.log"; bad "boink new"; exit 1; }
mkdir -p "$web/specs"
cat >"$web/specs/counter.scm" <<'SCM'
(test "counter goes up"
  (setup)
  (steps
    (click (role button :name "+"))
    (expect-text (css "b") "1")))
SCM
boink_test "$web" web
if [ $rc = 0 ] && has web "specs (blitz): counter.scm  passed 2 of 2"; then
	ok "web: a web app runs on the Blitz host"
else
	show web
	bad "web: rc $rc"
fi

printf 'app [Model, main] {\n\tpf: platform "%s/platforms/dvui/main.roc",\n}\n' "$rel" >"$app/dvui.roc"
boink_test "$app" dvui --spec=add.scm dvui.roc
if [ $rc = 1 ] && has dvui "dvui.roc is not on the web or Blitz platform"; then
	ok "dvui: a DVUI app does not run on the Blitz host"
else
	show dvui
	bad "dvui: rc $rc"
fi
exit $fail
