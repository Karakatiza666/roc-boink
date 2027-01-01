# The project of many apps of the cases project_dev and project_test, sourced by their run.sh:
# `shop` (routed, base `/`) and `admin` (routed, base `/admin`), both with the component `Card` of
# the local package `shared`, `www/robots.txt`, and a server of `/api` in server/main.roc.
# make_project DIR REPO: write it into DIR (the paths of the headers are relative to REPO).
make_project() {
	local proj=$1 repo=$2
	rel() { realpath --relative-to="$1" "$repo/$2"; }
	mkdir -p "$proj/shared" "$proj/www" "$proj/server" "$proj/shop/routes" "$proj/admin/routes"
	printf 'package [Card] {\n\tcore: "%s",\n\thtml: "%s",\n}\n' "$(rel "$proj/shared" packages/core/main.roc)" "$(rel "$proj/shared" packages/html/main.roc)" > "$proj/shared/main.roc"
	printf '<script lang="roc" component>\nBinds : {}\n</script>\n\n<p class="card">card one</p>\n' > "$proj/shared/Card.boink"
	echo 'User-agent: *' > "$proj/www/robots.txt"
	cp "$repo/tests/boink/dev_fullstack/api.roc" "$proj/server/main.roc"

	# build_roc DIR FIELDS [IMPORTS]: a Build.roc with the fields FIELDS.
	build_roc() {
		printf 'app [build] {\n\tpf: platform "%s",\n\tplugin: "%s",\n}\n\nimport plugin.Build\nimport plugin.Web\n%b\nbuild : Build\nbuild = Build.{\n\t%s\n}\n' \
			"$(rel "$1" platforms/plugin/main.roc)" "$(rel "$1" packages/plugin/main.roc)" "${3:-}" "$2" > "$1/Build.roc"
	}
	# app DIR TITLE: a routed web app that uses `Card`.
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
		printf '<script lang="roc">\nimport shared.Card\n</script>\n\n<main>\n\t<h1>%s</h1>\n\t<Card />\n</main>\n' "$2" > "$1/routes/Page.boink"
		mkdir -p "$1/routes/[...path]"
		printf '<p id="missing">Not found</p>\n' > "$1/routes/[...path]/Page.boink"
	}
	app "$proj/shop" Shop
	app "$proj/admin" Admin
	build_roc "$proj/admin" 'web: Web.site("out").base("/admin"),'
	build_roc "$proj" 'apps: ["shop/app.roc", "admin/app.roc"],
	server: Server.roc("server/main.roc").answers(Paths(["/api"])).env([("HELLO", "from the project")]),' 'import plugin.Server\n'
}
