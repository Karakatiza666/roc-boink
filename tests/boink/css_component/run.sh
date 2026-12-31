#!/usr/bin/env bash
# The stylesheet of a component (web-tooling 3.2.5, WT-P3): `Name.css` beside `Name.boink`. A web app
# with `Card.css`, a local package `ui` with `Badge.css`, a component `Gone` that nothing uses, and
# `www/style.css`.
# | Case        | Wanted                                                                             |
# |-------------|------------------------------------------------------------------------------------|
# | site        | `_pkg-ui-Badge.<hash>.css`, `Card.<hash>.css` and then `style.css` are linked; no Gone  |
# | template    | with a `www/index.html`, the component links are before its own stylesheet         |
# | single      | `Web.single` has the three stylesheets in its `<style>`, in that order             |
# | dev         | an edit of `Card.css` or `Badge.css` sends `css`, with no build and no `reload`;   |
# |             | a later change of `www/` writes the site with the new text                         |
# | dev removed | with `Card.css` gone there is a build, and the page has no link to it              |
# With `CSS_COMPONENT_BROWSER=1` headless Chromium checks the styles and the swap too
# (tests/e2e/css_component.mjs).
# Usage: run.sh <boink> <roc> <work dir> [<port of boink dev, 8900-8999>]
set -u
boink=$(cd "$(dirname "$1")" && pwd)/$(basename "$1")
roc=$2 work=$3 port=${4:-8952}
repo=$(cd "$(dirname "$0")/../../.." && pwd)
here=$repo/tests/boink
fail=0
export PLAYWRIGHT_BROWSERS_PATH="$repo/tools/ms-playwright" PW="$repo/tools/playwright/node_modules/playwright/index.mjs"
rm -rf "$work"; mkdir -p "$work"
work=$(cd "$work" && pwd)
rel() { realpath --relative-to="$1" "$repo/$2"; }
ok() { echo "ok   $1"; }
bad() { echo "FAIL $1"; fail=1; }

# component DIR NAME CLASS: a component template that is one element of the class.
component() {
	printf '<script lang="roc" component>\nBinds : {}\n</script>\n\n<p class="%s shared">%s</p>\n' "$3" "$3" > "$1/$2.boink"
}
ui=$work/ui app=$work/app
mkdir -p "$ui" "$app/www"
printf 'package [Badge] {\n\tcore: "%s",\n\thtml: "%s",\n}\n' "$(rel "$ui" packages/core/main.roc)" "$(rel "$ui" packages/html/main.roc)" > "$ui/main.roc"
component "$ui" Badge badge
printf '.badge { background-color: rgb(1, 0, 0) }\n.shared { color: rgb(1, 0, 0) }\n' > "$ui/Badge.css"
component "$app" Card card
printf '.card { background-color: rgb(2, 0, 0) }\n.shared { color: rgb(2, 0, 0) }\n.kept { color: rgb(2, 0, 0) }\n' > "$app/Card.css"
component "$app" Gone gone
printf '.gone { color: rgb(9, 0, 0) }\n' > "$app/Gone.css"
printf '.kept { color: rgb(3, 0, 0) }\n' > "$app/www/style.css"
cat > "$app/app.roc" <<A
app [Model, main] {
	pf: platform "$(rel "$app" platforms/web/main.roc)",
	core: "$(rel "$app" packages/core/main.roc)",
	html: "$(rel "$app" packages/html/main.roc)",
	ui: "../ui/main.roc",
}

import core.App
import core.View
import core.Ctx
import core.Template
import Page

Model : Page.Model

main = App.{ init!, view, ops }

init! : Str, Ctx(Model) => Model
init! = |flags, ctx| Page.init!(flags, ctx)

view : View(Model)
view = Page.view

ops : (Template.Block -> Ctx(Model)), (Template.Block, View(Model) => {}) -> Template(Model)
ops = Page.ops
A
cat > "$app/Page.boink" <<'T'
<script lang="roc">
import core.Ctx
import ui.Badge
import Card

Model : { n : U64 }

init! : Str, Ctx(Model) => Model
init! = |_flags, _ctx| { n: 0 }
</script>

<main>
	<Badge />
	<Card />
	<p class="kept">kept</p>
</main>
T

# links FILE: the hrefs of the stylesheet links of a shell, in order, one line.
links() { grep -o '<link rel="stylesheet" href="[^"]*"' "$1" | sed 's/.*href="//; s/"$//; s/\.[0-9A-Za-z]\{8\}\.css$/.HASH.css/' | tr '\n' ' '; }
# is NAME WANT GOT
is() { if [ "$2" = "$3" ]; then ok "$1"; else bad "$1: want '$2', got '$3'"; fi; }
build() { (cd "$app" && timeout 600 "$boink" build --check --roc="$roc" app.roc > "$work/build.log" 2>&1) || { bad "$1: the build"; tail -40 "$work/build.log"; return 1; }; }

if build site; then
	is "site: the package's stylesheet, the app's, then www/" "_boink/_pkg-ui-Badge.HASH.css _boink/Card.HASH.css style.css " "$(links "$app/dist/index.html")"
	cmp -s "$app/Card.css" "$app"/dist/_boink/Card.*.css && ok "site: the file of Card.css" || bad "site: _boink/Card.<hash>.css is not Card.css"
	cmp -s "$ui/Badge.css" "$app"/dist/_boink/_pkg-ui-Badge.*.css && ok "site: the file of Badge.css" || bad "site: _boink/_pkg-ui-Badge.<hash>.css is not Badge.css"
	grep -rq 'rgb(9, 0, 0)' "$app/dist" && bad "site: Gone.css, of no used component, is in the site" || ok "site: no Gone.css"
	[ -n "${CSS_COMPONENT_BROWSER:-}" ] && { timeout 200 node "$repo/tests/e2e/css_component.mjs" site "$app/dist" || fail=1; }
fi

printf '<!DOCTYPE html>\n<html><head><title>t</title>\n<link rel="stylesheet" href="style.css">\n</head><body><div id="app"></div></body></html>\n' > "$app/www/index.html"
if build template; then
	is "template: the component links are before the page's own" "_boink/_pkg-ui-Badge.HASH.css _boink/Card.HASH.css style.css " "$(links "$app/dist/index.html")"
fi
rm "$app/www/index.html"

printf 'app [build] {\n\tpf: platform "%s",\n\tplugin: "%s",\n}\n\nimport plugin.Build\nimport plugin.Web\n\nbuild : Build\nbuild = Build.{ web: Web.single("one.html") }\n' "$(rel "$app" platforms/plugin/main.roc)" "$(rel "$app" packages/plugin/main.roc)" > "$app/Build.roc"
if build single; then
	got=$(grep -o 'rgb([0-9], 0, 0)' "$app/one.html" | tr -d ' ' | uniq | tr '\n' ' ')
	is "single: the stylesheets are inline, the package's first and www/ last" "rgb(1,0,0) rgb(2,0,0) rgb(3,0,0) " "$got"
	grep -q '<link rel="stylesheet"' "$app/one.html" && bad "single: a stylesheet link is left" || ok "single: no stylesheet link"
fi
rm -rf "$app/Build.roc" "$app/one.html"

# wait_for TEXT FILE: until the file has the text; fails when `boink dev` ended.
wait_for() { for _ in $(seq 2400); do grep -qF -- "$1" "$2" 2>/dev/null && return 0; kill -0 "$dev" 2>/dev/null || return 1; sleep 0.25; done; return 1; }
msgs=$work/messages
python3 -I "$here/dev_sse.py" "$msgs" "$boink" dev --roc="$roc" --port="$port" --max-seconds=500 "$app/app.roc" 2> "$work/dev.log" &
dev=$!
url=http://127.0.0.1:$port
# TERM: a background job of a script ignores INT, and boink dev keeps that, so INT waits for --max-seconds.
stop_dev() { pkill -TERM -P "$dev" 2>/dev/null; wait "$dev" 2>/dev/null; }
trap stop_dev EXIT
if wait_for '"type":"reload","build":1' "$msgs"; then
	is "dev: the links of the shell" "_boink/css/_pkg-ui-Badge.css _boink/css/Card.css style.css " "$(curl -s "$url/" | grep -o '<link rel="stylesheet" href="[^"]*"' | sed 's/.*href="//; s/"$//' | tr '\n' ' ')"
	for pair in "$app/Card.css css/Card.css" "$ui/Badge.css css/_pkg-ui-Badge.css"; do
		set -- $pair
		printf '.edited { color: rgb(4, 0, 0) }\n' >> "$1"
		if wait_for "\"type\":\"css\",\"path\":\"${2#css/}\"" "$msgs"; then ok "dev: css event for ${2#css/}"; else bad "dev: no css event for ${2#css/}"; cat "$msgs"; tail -20 "$work/dev.log"; fi
		cmp -s "$1" <(curl -s "$url/_boink/$2") && ok "dev: the server has the new ${2#css/}" || bad "dev: the server has an old ${2#css/}"
	done
	sleep 2
	is "dev: no build for a stylesheet" 1 "$(grep -c '^boink dev: build ' "$work/dev.log")"
	is "dev: one reload, of build 1" 1 "$(grep -c '"type":"reload"' "$msgs")"
	# A change of www/ writes the site again, from the package's copy: it has the edit.
	printf 'x\n' > "$app/www/x.txt"
	for _ in $(seq 400); do [ "$(grep -c '"type":"reload"' "$msgs")" -ge 2 ] && break; sleep 0.25; done
	cmp -s "$ui/Badge.css" <(curl -s "$url/_boink/css/_pkg-ui-Badge.css") && ok "dev: a write of the site keeps the edit of Badge.css" || bad "dev: a write of the site lost the edit of Badge.css"
	rm "$app/Card.css"
	if wait_for '"type":"reload","build":2' "$msgs"; then
		is "dev removed: no link to Card.css" "_boink/css/_pkg-ui-Badge.css style.css " "$(curl -s "$url/" | grep -o '<link rel="stylesheet" href="[^"]*"' | sed 's/.*href="//; s/"$//' | tr '\n' ' ')"
		# The package's copy has the text of the edit, so a later write of the site keeps it.
		grep -q edited <(curl -s "$url/_boink/css/_pkg-ui-Badge.css") && ok "dev: the build keeps the edit of Badge.css" || bad "dev: the edit of Badge.css is lost"
	else
		bad "dev removed: no build after Card.css went"; tail -20 "$work/dev.log"
	fi
else
	bad "dev: no build 1"; tail -40 "$work/dev.log"
fi
stop_dev
trap - EXIT
if [ -n "${CSS_COMPONENT_BROWSER:-}" ]; then
	printf '.card { background-color: rgb(2, 0, 0) }\n.shared { color: rgb(2, 0, 0) }\n.kept { color: rgb(2, 0, 0) }\n' > "$app/Card.css"
	timeout 300 node "$repo/tests/e2e/css_component.mjs" dev "$app" "$boink" "$roc" "$port" || fail=1
fi

exit $fail
