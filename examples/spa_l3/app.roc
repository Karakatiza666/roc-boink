app [Model, main] {
	core: "../../packages/core/main.roc",
	html: "../../packages/html/main.roc",
	pf: platform "../../platforms/web/main.roc",
}

import core.App
import core.View
import core.Ctx
import core.Template
import html.Html
import Routes

# The client of the served SPA example (docs/BOINK_CONSOLIDATE.md DP3): a counter that shows
# the path it was opened at. The server answers every path with no file extension with the
# same dist/index.html (a deep link); the boot that `boink build` writes passes the URL and the
# history index as the flags, and the router (routes/) takes the path from them, so `#path`
# shows which link the browser opened. scripts/spa.sh build builds it in the release flavor.
Model : Routes.Model

main = App.{ init!, view, ops }

init! : Str, Ctx(Model) => Model
init! = |flags, ctx| Routes.init!(flags, ctx)

view : View(Model)
view = Routes.view

ops : (Template.Block -> Ctx(Model)), (Template.Block, View(Model) => {}) -> Template(Model)
ops = Routes.ops

# The model of the flags that the boot of `boink build` writes: the URL, then the history index.
at : Str -> Model
at = |url| Routes.start("${url}\n0")

page_of : Str -> Str
page_of = |url| Html.render(view, at(url))

expect page_of("/a/b").contains("<p id=\"path\">/a/b</p>")
expect page_of("/").contains("<p id=\"path\">/</p>")
expect page_of("/").contains("<span id=\"count\">0</span>")
