app [Model, main] {
	core: "../../../packages/core/main.roc",
	mobile: "../../../packages/mobile/main.roc",
	pf: platform "../../../platforms/android/main.roc",
}

import core.App
import core.View
import core.Ctx
import core.Template
import core.TestHost
import Routes

# Sheets and covers (NV8): a page's `screen` gives its `screen` element the attribute `present`. A
# page with no `screen` is a push. The expects drive the port `boink.nav` as the host does.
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

navs : TestHost(Model), List(Str) -> TestHost(Model)
navs = |h, es| es.fold(h, |acc, e| acc.fire_on("port", 0, "port", e))

# Each screen has the presentation of its page: the page's `screen`, else a push.
expect {
	t = navs(at("/"), ["push\n1\n/compose", "push\n2\n/posts/3", "push\n3\n/about"]).html()
	t.contains("out=\"screen\" present=\"push\"><column><text>home") and t.contains("present=\"half-sheet\"><column><text-field") and t.contains("present=\"push\"><column><button id=\"like\"") and t.contains("present=\"cover\"><column><bar") and t.split_on("present=").len() == 5
}

# A sheet is an entry of the stack: the page below stays with its state.
expect {
	h = navs(at("/").fire_on("#open", 0, "click", ""), ["push\n1\n/compose"])
	t = h.html()
	h.model().stack.len() == 2 and t.contains("home opened 1 url / at 0") and t.contains("compose url /compose at 1") and h.lawful()
}

# A push in a sheet, then the close of the sheet (a pop of two): the first page again, with its state.
expect {
	h = navs(at("/").fire_on("#open", 0, "click", ""), ["push\n1\n/compose", "push\n2\n/posts/3", "pop\n0\n/"])
	t = h.html()
	h.model().stack.len() == 1 and t.contains("home opened 1 url / at 0") and !t.contains("compose") and h.lawful()
}

