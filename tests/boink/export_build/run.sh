#!/usr/bin/env bash
# The export platform (docs/design/static-export-design.md 7.1; platforms/web/export.roc): a web
# app built with `boink build --export` answers one JSON line for each request line.
# Usage: run.sh <boink> <roc> <work dir> (the work dir is as deep as this directory, so the
# relative paths of the app's header hold)
#
# | Case   | App                                    | Expected                                      |
# |--------|----------------------------------------|-----------------------------------------------|
# | routes | app.roc, routes/                       | routes.txt: each page of `pages`, a guard's redirect with nothing of its page, the pending part of an `{#await}`, the not-found page, bad requests |
# | render | the body and the title of one reply    | equal to `Html.render` and `Html.title_of` (a `roc test` in boink's copy) |
# | crash  | routes, /crash/0                       | the reply names the crash; exit 3; a new run answers the next page |
# | base   | routes, with a base in Build.roc       | the same URLs with no base, links with it     |
# | plain  | plain/ (no routes)                     | plain.txt: one page `/`                       |
# | wasm   | plain/ on the release platform, with and without `export` in its `App` | the same wasm |
# | not-web | `main` is no literal                  | a message, exit 1                             |
#
# BLESS=1 writes the goldens.
set -u
boink=$1 roc=$2 work=$3
here=$(cd "$(dirname "$0")" && pwd)
fail=0
bad() { echo "FAIL export_build: $*"; fail=1; }
rm -rf "$work"; mkdir -p "$(dirname "$work")"; cp -r "$here" "$work"
work=$(cd "$work" && pwd)

# build NAME DIR: the export program of DIR/app.roc at $work/NAME.bin.
build() {
  if ! timeout 600 "$boink" build --export --roc="$roc" --output="$work/$1.bin" "$2/app.roc" > "$work/$1.log" 2>&1; then
    bad "$1: no export program"; tail -40 "$work/$1.log"; exit 1
  fi
}
# ask NAME LINE...: the replies of the program.
ask() { local n=$1; shift; printf '%s\n' "$@" | timeout 60 "$work/$n.bin"; }
url() { printf '{"op":"render","url":"%s"}' "$1"; }
golden() {
  [ -z "${BLESS:-}" ] || cp "$work/$1.got" "$here/$1.txt"
  diff -u "$here/$1.txt" "$work/$1.got" || bad "$1: the replies differ from $1.txt"
}

build routes "$work"
ask routes '{"op":"pages"}' "$(url /)" "$(url /docs/intro)" "$(url /docs/a%20b%2F%C3%BC)" "$(url /members)" "$(url /slow)" "$(url /crash/5)" "$(url /no/page)" '{"op":"not_found","url":"/404"}' \
  '{"op":"nope"}' 'nope' '{"op":"render"}' > "$work/routes.got" || bad "routes: exit $?"
golden routes
! grep -q SECRET "$work/routes.got" || bad "a hidden page is in a reply"
! ldd "$work/routes.bin" > /dev/null 2>&1 || ldd "$work/routes.bin" | grep -q 'statically linked' || bad "the program is not static"

# The body is what a server sends.
python3 -I - "$work/routes.got" "$work/app.roc" > "$work/.boink/app-export/RenderTest.roc" <<'PY' || bad "render: no test"
import json, sys
page = json.loads(open(sys.argv[1]).read().split("\n")[2])
src = open(sys.argv[2]).read()
roc = lambda s: '"' + s.replace("\\", "\\\\").replace('"', '\\"').replace("\n", "\\n").replace("$", "\\$") + '"'
head = src[:src.index("import core.App")].replace('"../../../', '"../../../../../')
print(head + src[src.index("import core.App"):].replace("import Routes", "import html.Html\nimport Routes"))
print('model = Routes.start("/docs/intro\\n0")\n')
print(f'expect Html.render(view, model) == {roc(page["body"])}\n')
print(f'expect Html.title_of(view, model) == {roc(page["title"])}\n')
print(f'expect Html.head_of(view, model) == {roc(page["head"])}')
PY
out=$(cd "$work/.boink/app-export" && timeout 300 "$roc" test --specialize=yes RenderTest.roc 2>&1)
printf '%s\n' "$out" | grep -q '^All ([0-9]*) tests passed' || { bad "render: not equal to Html.render"; printf '%s\n' "$out" | tail -30; }

# A crash: the reply names it, and the program ends. A new one goes on.
ask routes "$(url /crash/5)" "$(url /crash/0)" "$(url /)" > "$work/crash.got"
rc=$?
[ $rc = 3 ] || bad "crash: exit $rc, not 3"
[ "$(wc -l < "$work/crash.got")" = 2 ] || bad "crash: not two replies"
tail -1 "$work/crash.got" | grep -qF '{"ok":false,"crash":"no \"zero\" here' || { bad "crash: the reply"; cat "$work/crash.got"; }

# A base path: the export's URLs have none, as the flags of the boot.
cat > "$work/Build.roc" <<'ROC'
app [build] {
	pf: platform "../../../platforms/plugin/main.roc",
	plugin: "../../../packages/plugin/main.roc",
}

import plugin.Build
import plugin.Web

build : Build
build = Build.{ web: Web.site("dist").base("/site") }
ROC
build base "$work"
ask base '{"op":"pages"}' "$(url /members)" "$(url /docs/intro)" > "$work/base.got" || bad "base: exit $?"
cmp -s <(head -1 "$work/base.got") <(head -1 "$work/routes.got") || { bad "base: other URLs"; head -1 "$work/base.got"; }
[ "$(sed -n 2p "$work/base.got")" = '{"moved":"/login","ok":true}' ] || { bad "base: moved"; sed -n 2p "$work/base.got"; }
sed -n 3p "$work/base.got" | grep -qF 'href=\"/site/docs/intro\" class=\"here\"' || { bad "base: the link"; sed -n 3p "$work/base.got"; }

build plain "$work/plain"
ask plain '{"op":"pages"}' "$(url /)" > "$work/plain.got" || bad "plain: exit $?"
golden plain

# `App.export` costs nothing in the browser: no platform but the export one reads it.
wasm() {
  timeout 600 "$boink" build --roc="$roc" --replace-dep "$work/../../../platforms/web/main.roc" "$work/../../../platforms/web/release.roc" \
    --target=wasm32 --wasm-stack-size=1048576 --opt=size --output="$work/$1.wasm" "$work/plain/app.roc" > "$work/$1.log" 2>&1 \
    || { bad "wasm: no $1.wasm"; tail -20 "$work/$1.log"; }
}
wasm without
sed -i 's/^main = App.{ init!, view, ops }/main = App.{ init!, view, ops, export: { pages: |{}| [{ url: "\/only-in-the-export", page: "", value: "", opens: "" }], moved: |_| "" } }/' "$work/plain/app.roc"
grep -q only-in "$work/plain/app.roc" || bad "wasm: the app has no export"
wasm with
cmp "$work/without.wasm" "$work/with.wasm" || bad "wasm: export changes the wasm"

sed -i 's/^main = App.{.*/main = made\n\nmade = App.{ init!, view, ops }/' "$work/plain/app.roc"
if timeout 60 "$boink" build --export --roc="$roc" --output="$work/x.bin" "$work/plain/app.roc" > "$work/not.log" 2>&1; then bad "not-literal: exit 0"; fi
grep -q 'is not an `App.{ ... }` literal: boink cannot export its pages' "$work/not.log" || { bad "not-literal: the message"; cat "$work/not.log"; }
[ $fail = 0 ] && echo "export_build ok"
exit $fail
