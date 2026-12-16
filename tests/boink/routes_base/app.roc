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

# RT3: `Build.roc` serves the site under `/docs`: `href` writes the base, `parse` takes a URL
# with it or without it.
Model : Routes.Model

main = App.{ init!, view, ops }

init! : Str, Ctx(Model) => Model
init! = |flags, ctx| Routes.init!(flags, ctx)

view : View(Model)
view = Routes.view

ops : (Template.Block -> Ctx(Model)), (Template.Block, View(Model) => {}) -> Template(Model)
ops = Routes.ops

expect Route.href(About) == "/docs/about" and Route.href(Index) == "/docs" and Route.href(Id({ id: 3 })) == "/docs/3"
expect Route.parse("/docs/about") == About and Route.parse("/docs") == Index and Route.parse("/docs/") == Index
expect Route.parse("/docs/3?x=1#y") == Id({ id: 3 }) and Route.parse("/about") == About

# `/docsx` does not start with the base as a segment: it is a path of its own.
expect Route.parse("/docsx") == Path({ path: ["docsx"] })

expect {
	h = TestHost.start(view, Routes.start("/docs"))
	h.html().contains("<a id=\"about\" href=\"/docs/about\">About</a>") and h.lawful()
}
