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
import Routes

# The web build of the same directory: the files of `web`, else `Page.boink`; no layout is for the web.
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
	t = at("/").html()
	t.contains("<main>web home</main>") and !t.contains("layout") and !t.contains("mobile")
}

expect at("/posts/7").html().contains("<main>post 7</main>")
