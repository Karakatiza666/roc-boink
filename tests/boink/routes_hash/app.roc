app [Model, main] {
	pf: platform "../../../platforms/web/main.roc",
	core: "../../../packages/core/main.roc",
	html: "../../../packages/html/main.roc",
}

import core.App
import core.View
import core.Ctx
import core.Template
import core.TestHost
import Route
import Routes

# RT3: `Build.roc` asks for hash URLs: `href` writes `#/...`, `parse` takes a URL with the `#`
# or without it, and a URL that no page matches is `NotFound` (this tree has no catch-all).
Model : Routes.Model

main = App.{ init!, view, ops }

init! : Str, Ctx(Model) => Model
init! = |flags, ctx| Routes.init!(flags, ctx)

view : View(Model)
view = Routes.view

ops : (Template.Block -> Ctx(Model)), (Template.Block, View(Model) => {}) -> Template(Model)
ops = Routes.ops

expect Route.href(About) == "#/about" and Route.href(Index) == "#/" and Route.href(Id({ id: 3 })) == "#/3"
expect Route.parse("#/about") == About and Route.parse("#/") == Index and Route.parse("/about") == About
expect Route.parse("#/3?x=1") == Id({ id: 3 }) and Route.parse("#/x/y") == NotFound("/x/y")
expect Route.href(NotFound("/x/y")) == "#/x/y"

expect {
	h = TestHost.start(view, Routes.start("/"))
	h.html().contains("<a id=\"about\" href=\"#/about\">About</a>") and h.lawful()
}
