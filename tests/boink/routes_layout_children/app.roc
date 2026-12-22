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

# A root layout that only renders its page: it has no `Model` and no text hole.
Model : Routes.Model

main = App.{ init!, view, ops }

init! : Str, Ctx(Model) => Model
init! = |flags, ctx| Routes.init!(flags, ctx)

view : View(Model)
view = Routes.view

ops : (Template.Block -> Ctx(Model)), (Template.Block, View(Model) => {}) -> Template(Model)
ops = Routes.ops

at : Str -> TestHost(Model)
at = |url| TestHost.start(view, Routes.start("${url}\n0\n"))

expect {
	h = at("/")
	h.html().contains("<h1 id=\"home\">Home</h1>") and h.lawful()
}

expect at("/about").html().contains("<h1 id=\"about\">About</h1>")

expect at("/x").html().contains("<p id=\"not-found\">Nothing here</p>")
