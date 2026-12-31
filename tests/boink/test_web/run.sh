#!/usr/bin/env bash
# `boink test --host=web` (zig/boink/src/spectest.zig `Web`): the web specs in headless Chromium,
# on the checkout's runner (tests/spec/web.roc) and the browser in tools/ms-playwright
# (BOINK_SPEC_BROWSER_DIR, so nothing is downloaded).
# | Case     | App and run                                        | Want                                            |
# |----------|----------------------------------------------------|-------------------------------------------------|
# | default  | plain `boink test` in the new web project          | exit 0; the spec runs on the native host        |
# | counter  | the web template, --host=web                       | exit 0; its counter.scm passes, no (app ...)    |
# | broken   | a wrong expectation                                | exit 1; the fail line                           |
# | release  | --flavor=release                                   | exit 0 on the release build                     |
# | routes   | the routed template, a link click (`hosts web`)    | exit 0; the click moves to /about               |
# | role     | the routed template on --host=native, a role link  | exit 0 (a `section` sent Dom.name_of round for ever) |
# | ssr      | examples/ssr with server.roc in Build.roc, a page  | exit 0; the page is the app server's            |
# | install  | --install-browser with BOINK_SPEC_BROWSER_DIR      | exit 0, nothing to install                      |
# | package  | an effect of a package, --host=web                 | exit 0; `words/Words.shout` runs its JS, and a staged answer of that name replaces it |
# | flavor   | --flavor=debug                                     | exit 2                                          |
# Usage: run.sh <boink> <roc> <work dir> (from the repo root; the work dir is four levels deep).
set -u
boink=$1 roc=$2 work=$3
here=$(cd "$(dirname "$0")" && pwd)
root=$(cd "$here/../../.." && pwd)
case $boink in /*) ;; *) boink=$PWD/$boink ;; esac
case $roc in */*) roc=$(cd "$(dirname "$roc")" && pwd)/$(basename "$roc") ;; esac
export BOINK_SPEC_BROWSER_DIR=$root/tools/ms-playwright
fail=0
ok() { echo "PASS test_web: $1"; }
bad() { echo "FAIL test_web: $1"; fail=1; }
rm -rf "$work"
mkdir -p "$work"
work=$(cd "$work" && pwd)

# new_app DIR ARGS...: `boink new` with the paths of this checkout. DIR/src is the app directory.
new_app() {
	local dir=$1 rel
	shift
	rel=$(python3 -I -c 'import os, sys; print(os.path.relpath(sys.argv[1], sys.argv[2]))' "$root" "$dir/src")
	printf 'roc-boink-web %s\nroc-boink-core %s\nroc-boink-html %s\n' "$rel/platforms/web/main.roc" "$rel/packages/core/main.roc" "$rel/packages/html/main.roc" >"$work/urls.txt"
	timeout 60 "$boink" new "$dir" --urls="$work/urls.txt" "$@" >"$work/new.log" 2>&1 || { cat "$work/new.log"; bad "boink new $*"; exit 1; }
}
# boink_test NAME DIR ARGS...: boink test in DIR; output in $work/NAME.out, exit in $rc.
boink_test() {
	local name=$1 dir=$2
	shift 2
	(cd "$dir" && timeout 900 "$boink" test --roc="$roc" "$@") >"$work/$name.out" 2>&1
	rc=$?
}
has() { grep -qF -- "$2" "$work/$1.out"; }
show() { tail -40 "$work/$1.out"; }

new_app "$work/counter"
app=$work/counter/src
boink_test default "$work/counter"
if [ $rc = 0 ] && has default "specs (native): counter.scm  passed 6 of 6" && has default "specs (native): 1 of 1 passed"; then
	ok "default: plain boink test of a new web project runs its spec on the native host"
else
	show default
	bad "default: rc $rc"
fi
boink_test counter "$app" --host=web --specs-only
if [ $rc = 0 ] && has counter "specs (web): counter.scm  passed 6 of 6" && has counter "specs (web): 1 of 1 passed"; then
	ok "counter: the template's spec passes in the browser"
else
	show counter
	bad "counter: rc $rc"
fi

# A JS effect of a package (jsfx.zig): its name has the package's key, and the file is in the
# site by that name.
new_app "$work/pkg"
pkg=$work/pkg/src
rm "$pkg"/specs/counter.scm
mkdir -p "$work/words"
printf 'package [Words] {\n\tcore: "%s",\n}\n' "$(python3 -I -c 'import os, sys; print(os.path.relpath(sys.argv[1], sys.argv[2]))' "$root/packages/core/main.roc" "$work/words")" >"$work/words/main.roc"
printf 'import core.Js\n\nWords :: [].{\n\tshout : Js.Call(Str, Str, [Never])\n\tshout = Js.call("Words.shout")\n}\n' >"$work/words/Words.roc"
printf 'export const shout = (text) => text.toUpperCase() + "!";\n' >"$work/words/Words.js"
sed -i 's|^\tpf: platform|\twords: "../../words/main.roc",\n&|; s|^import core.App|import words.Words\n&|' "$pkg/app.roc"
cat >"$pkg/lib/components/Counter.boink" <<'BOINK'
<script lang="roc">
import core.Ctx
import words.Words

Model : { word : Str }

init! : Str, Ctx(Model) => Model
init! = |_args, _ctx| { word: "" }
</script>

<div>
	<button onclick={|_, ctx| ctx.run!(Words.shout.task("hi", |r| |m| { ..m, word: r ?? "failed" }))}>Shout</button>
	<p id="word">{word}</p>
</div>
BOINK
cat >"$pkg/specs/real.scm" <<'SCM'
(test "the effect of a package runs its JS"
  (setup (hosts web))
  (steps
    (click (role button :name "Shout"))
    (expect-text (css "#word") "HI!")
    (expect-js-call "words/Words.shout" 1 "\"hi\"")))
SCM
cat >"$pkg/specs/staged.scm" <<'SCM'
(test "a staged answer of a package's effect"
  (setup (hosts web))
  (steps
    (answer-js "words/Words.shout" ok "\"staged\"")
    (click (role button :name "Shout"))
    (expect-text (css "#word") "staged")))
SCM
boink_test package "$pkg" --host=web --specs-only
if [ $rc = 0 ] && has package "specs (web): real.scm  passed 3 of 3" && has package "specs (web): staged.scm  passed 3 of 3"; then
	ok "package: an effect of a package runs in the browser"
else
	show package
	bad "package: rc $rc"
fi

sed -i 's/(expect-visible (text "1"))/(expect-visible (text "7"))/' "$app/specs/counter.scm"
boink_test broken "$app" --host=web --specs-only
if [ $rc = 1 ] && has broken 'fail 6 expect-visible text "7"' && has broken "specs (web): counter.scm  FAIL" && has broken "0 of 1 passed"; then
	ok "broken: a wrong expectation fails with exit 1"
else
	show broken
	bad "broken: rc $rc"
fi
sed -i 's/(expect-visible (text "7"))/(expect-visible (text "1"))/' "$app/specs/counter.scm"

boink_test release "$app" --host=web --specs-only --flavor=release
if [ $rc = 0 ] && has release "specs (web): counter.scm  passed 6 of 6" && grep -q 'check: false' "$app/.boink/test/web/0-app/site/_boink/boot.js"; then
	ok "release: the spec passes on the release build"
else
	show release
	bad "release: rc $rc"
fi

new_app "$work/routes" --routes
routes=$work/routes/src
cat >"$routes/specs/link.scm" <<'SCM'
; A link of the layout: the router moves to its page.
(test "a link click moves to the page"
  (setup (hosts web))
  (steps
    (click (role link :name "About"))
    (expect-visible (text "The page of the URL /about: routes/about/Page.boink."))))
SCM
cat >"$routes/specs/role.scm" <<'SCM'
; A role locator on a page with a <section>.
(test "the link by its role"
  (setup)
  (steps (expect-visible (role link :name "About"))))
SCM
boink_test routes "$routes" --host=web --specs-only
if [ $rc = 0 ] && has routes "specs (web): link.scm  passed 2 of 2" && has routes "specs (web): 3 of 3 passed"; then
	ok "routes: a link click moves the router"
else
	show routes
	bad "routes: rc $rc"
fi
boink_test role "$routes" --host=native --specs-only --spec=role.scm
if [ $rc = 0 ] && has role "specs (native): role.scm  passed 1 of 1"; then
	ok "role: a role locator on a page with a section, on the native host"
else
	show role
	bad "role: rc $rc"
fi

ssr=$work/ssr
cp -r "$root/examples/ssr" "$ssr"
rm -rf "$ssr/specs" "$ssr/.boink" "$ssr/dist"
for f in app.roc server.roc; do sed -i 's#"\.\./\.\./#"../../../../#g' "$ssr/$f"; done
cat >"$ssr/Build.roc" <<ROC
app [build] {
	pf: platform "../../../../platforms/plugin/main.roc",
	plugin: "../../../../packages/plugin/main.roc",
}

import plugin.Build
import plugin.Server

build : Build
build = Build.{
	server: Server.roc("server.roc").env([("GREETS_DB", "$work/greets.db")]),
}
ROC
mkdir -p "$ssr/specs"
cat >"$ssr/specs/items.scm" <<'SCM'
; The page of the app server: rendered from the request, then adopted by the browser.
(test "ssr: the request gives the model"
  (setup
    (page "/items/3?name=Ada")
    (hosts web))
  (steps
    (expect-status "/items/3?name=Ada" 200)
    (expect-body-has "/items/3?name=Ada" "<h1 id=\"hello\" title=\"Ada\">Hello, Ada!</h1>")
    (expect-adopted)
    (expect-count (css "#items li") 3)
    (click (css "#inc"))
    (expect-text (css "#count") "1")))
SCM
boink_test ssr "$ssr" --host=web --specs-only
if [ $rc = 0 ] && has ssr "specs (web): items.scm  passed 6 of 6" && [ -e "$ssr/.boink/app/test/server.log" ]; then
	ok "ssr: the spec of a page of the app server passes"
else
	show ssr
	cat "$ssr/.boink/app/test/server.log" 2>/dev/null | tail -20
	bad "ssr: rc $rc"
fi

boink_test install "$app" --host=web --install-browser
if [ $rc = 0 ] && has install "BOINK_SPEC_BROWSER_DIR is set" && ! has install "passed"; then
	ok "install: nothing to install with BOINK_SPEC_BROWSER_DIR"
else
	show install
	bad "install: rc $rc"
fi

boink_test flavor "$app" --host=web --flavor=debug
if [ $rc = 2 ] && has flavor "no flavor \`debug\`"; then
	ok "flavor: an unknown flavor exits 2"
else
	show flavor
	bad "flavor: rc $rc"
fi
exit $fail
