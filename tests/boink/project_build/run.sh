#!/usr/bin/env bash
# `boink build` and `boink check` of a project of many apps (web-tooling 3.4, WT-M1). The project
# has a `Build.roc` with `apps` and no `app.roc`; `shop` (routed, base `/`) and `admin` (routed, base
# `/admin`) both use the component `Card` of the local package `shared`; `www/robots.txt` is at the
# root of the site.
#
# | Case   | What                                     | Result                                              |
# |--------|------------------------------------------|-----------------------------------------------------|
# | build  | `boink build` in the project directory   | one site: each app under its base, `www/` at the root, one line per app |
# | hosts  | the host configs of the site             | at the root only; `/admin` rules before those of `/`; JSON parses; `.htaccess` of `/admin` in its directory |
# | alone  | `boink build shop/app.roc`               | that app alone, into its own `shop/dist`            |
# | check  | `boink check` (also by the path of `Build.roc`) | exit 0                                       |
# | base   | `/admin` and `/admin`, `/admin` and `/admin/x` | PROJECT BASE, no build                        |
# | app    | an entry of `apps` that is not a web app | PROJECT APP                                         |
#
# Usage: run.sh <boink> <roc> <work dir> (scripts/boink-test.sh runs it from the repo root).
set -u
boink=$(cd "$(dirname "$1")" && pwd)/$(basename "$1")
roc=$2 work=$3
case $roc in */*) roc=$(cd "$(dirname "$roc")" && pwd)/$(basename "$roc") ;; esac
repo=$(cd "$(dirname "$0")/../../.." && pwd)
fail=0
bad() { echo "FAIL project_build: $*"; fail=1; }
rm -rf "$work"; mkdir -p "$work"
work=$(cd "$work" && pwd)
proj=$work/proj
rel() { realpath --relative-to="$1" "$repo/$2"; }

mkdir -p "$proj/shared" "$proj/www" "$proj/shop/routes/posts/[id=U64]" "$proj/admin/routes/users/[id=U64]"
printf 'package [Card] {\n\tcore: "%s",\n\thtml: "%s",\n}\n' "$(rel "$proj/shared" packages/core/main.roc)" "$(rel "$proj/shared" packages/html/main.roc)" > "$proj/shared/main.roc"
printf '<script lang="roc" component>\nBinds : {}\n</script>\n\n<p class="card">card</p>\n' > "$proj/shared/Card.boink"
echo 'User-agent: *' > "$proj/www/robots.txt"

# build_roc DIR FIELDS: a Build.roc with the fields FIELDS.
build_roc() {
	cat > "$1/Build.roc" <<ROC
app [build] {
	pf: platform "$(rel "$1" platforms/plugin/main.roc)",
	plugin: "$(rel "$1" packages/plugin/main.roc)",
}

import plugin.Build
import plugin.Web

build : Build
build = Build.{
	$2
}
ROC
}

# app DIR: a routed web app that uses `Card`.
app() {
	cat > "$1/app.roc" <<A
app [Model, main] {
	pf: platform "$(rel "$1" platforms/web/main.roc)",
	core: "$(rel "$1" packages/core/main.roc)",
	html: "$(rel "$1" packages/html/main.roc)",
	shared: "../shared/main.roc",
}

import core.App
import core.View
import core.Ctx
import core.Template
import Routes

Model : Routes.Model

main = App.{ init!, view, ops }

init! : Str, Ctx(Model) => Model
init! = |flags, ctx| Routes.init!(flags, ctx)

view : View(Model)
view = Routes.view

ops : (Template.Block -> Ctx(Model)), (Template.Block, View(Model) => {}) -> Template(Model)
ops = Routes.ops
A
	printf '<script lang="roc">\nimport shared.Card\n</script>\n\n<main>\n\t<Card />\n\t<a id="home" href={Route.href(Index)}>Home</a>\n</main>\n' > "$1/routes/Page.boink"
	mkdir -p "$1/routes/[...path]"
	printf '<p id="missing">Not found</p>\n' > "$1/routes/[...path]/Page.boink"
}
app "$proj/shop"
printf '<p id="post">Post {params.id}</p>\n' > "$proj/shop/routes/posts/[id=U64]/Page.boink"
app "$proj/admin"
printf '<p id="user">User {params.id}</p>\n' > "$proj/admin/routes/users/[id=U64]/Page.boink"
build_roc "$proj/admin" 'web: Web.site("out").base("/admin"),'
project_roc() { build_roc "$proj" "apps: [$1],"; }
project_roc '"shop/app.roc", "admin/app.roc"'

# run CASE WANT_EXIT ARGS...: boink in the project directory, the output in CASE.log.
run() {
	local c=$1 want=$2 rc
	shift 2
	(cd "$proj" && timeout 1200 "$boink" "$@" --roc="$roc" > "$work/$c.log" 2>&1)
	rc=$?
	[ "$rc" = "$want" ] || { bad "$c: exit $rc, not $want"; tail -30 "$work/$c.log"; return 1; }
}
has() { grep -qF -- "$2" "$work/$1.log" || { bad "$1: no '$2'"; tail -30 "$work/$1.log"; }; }

site=$proj/dist
if run build 0 build; then
	has build 'boink build: using the project Build.roc of the working directory'
	has build 'app: shop/app.roc at / (index.html, 404.html; 200 rewrites for posts/[id=U64])'
	has build 'app: admin/app.roc at /admin (index.html, 404.html; 200 rewrites for users/[id=U64])'
	has build 'site: dist/ (2 apps: / and /admin)'
	has build 'merge: .boink/project/hosts/{vercel.json,firebase.json,nginx.conf,Caddyfile}'
	for f in index.html 404.html _boink/boot.js robots.txt admin/index.html admin/404.html admin/_boink/boot.js \
		_redirects _headers staticwebapp.config.json .htaccess .nojekyll admin/.htaccess; do
		[ -f "$site/$f" ] || bad "build: no dist/$f"
	done
	for f in admin/_redirects admin/_headers admin/staticwebapp.config.json admin/.nojekyll admin/robots.txt; do
		[ ! -e "$site/$f" ] || bad "build: dist/$f (a host config of an app belongs at the root)"
	done
	[ ! -e "$proj/shop/dist" ] && [ ! -e "$proj/admin/out" ] || bad "build: an app wrote its own site directory"
	grep -q 'src="/admin/_boink/boot.js"' "$site/admin/index.html" || bad "build: the admin shell is not under /admin"
	grep -q 'src="/_boink/boot.js"' "$site/index.html" || bad "build: the shop shell is not at /"
	# hosts: the rules of /admin first, then those of /.
	a=$(grep -n '^/admin/users/:id ' "$site/_redirects" | head -1 | cut -d: -f1)
	s=$(grep -n '^/posts/:id ' "$site/_redirects" | head -1 | cut -d: -f1)
	[ -n "$a" ] && [ -n "$s" ] && [ "$a" -lt "$s" ] || { bad "hosts: _redirects: /admin is not before /"; cat "$site/_redirects"; }
	for f in "$site/staticwebapp.config.json" "$proj/.boink/project/hosts/vercel.json" "$proj/.boink/project/hosts/firebase.json"; do
		python3 -I -c 'import json,sys; json.load(open(sys.argv[1]))' "$f" 2> /dev/null || bad "hosts: not JSON: $f"
	done
	python3 -I -c '
import json,sys
r=json.load(open(sys.argv[1]))
assert r["responseOverrides"]["404"]["rewrite"]=="/404.html", r["responseOverrides"]
routes=[x["route"] for x in r["routes"]]
assert routes.index("/admin/users/*") < routes.index("/posts/*"), routes
' "$site/staticwebapp.config.json" || bad "hosts: staticwebapp.config.json"
	grep -q '^ErrorDocument 404 /admin/404.html$' "$site/admin/.htaccess" || bad "hosts: admin/.htaccess has not the 404 of /admin"
	grep -q '^location \^~ /admin/ {$' "$proj/.boink/project/hosts/nginx.conf" || bad "hosts: nginx.conf has no block of /admin"
fi

if run alone 0 build shop/app.roc; then
	has alone 'site: shop/dist/'
	[ -f "$proj/shop/dist/index.html" ] || bad "alone: no shop/dist/index.html"
fi
run check 0 check
run check_path 0 check Build.roc

rm -rf "$site"
build_roc "$proj/admin" 'web: Web.site("out").base("/"),'
if run base_same 1 build; then has base_same 'PROJECT BASE'; has base_same 'both have the base `/`'; fi
build_roc "$proj/shop" 'web: Web.site("dist").base("/admin/x"),'
build_roc "$proj/admin" 'web: Web.site("out").base("/admin"),'
if run base_inside 1 build; then has base_inside 'PROJECT BASE'; has base_inside 'is inside the base `/admin`'; fi
[ ! -e "$site" ] || bad "base: a site after PROJECT BASE"
rm "$proj/shop/Build.roc"

mkdir -p "$proj/tool"
printf 'app [main!] {\n\tpf: platform "https://github.com/niclas-ahden/basic-cli/releases/download/0.33.0/Fq5bDZLSFweKhmVmrg3pQQykCJmvqZsmijkN9fLwARv2.tar.zst",\n}\n\nmain! = |_args| Ok({})\n' > "$proj/tool/main.roc"
project_roc '"shop/app.roc", "tool/main.roc"'
if run not_web 1 build; then has not_web 'PROJECT APP'; has not_web '`tool/main.roc` is not a web app'; fi
exit $fail
