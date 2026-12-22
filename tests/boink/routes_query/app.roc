app [Model, main] {
	core: "../../../packages/core/main.roc",
	html: "../../../packages/html/main.roc",
	pf: platform "../../../platforms/web/main.roc",
}

import core.App
import core.Ctx
import core.Template
import core.TestHost
import core.View
import Routes

# `<boink:query>` in a page and in a layout (E1), and `ctx.at(field).debounce!` in a layout (E3).
# The web run is tests/spec/specs/route_query.scm.
Model : Routes.Model

main = App.{ init!, view, ops }

init! : Str, Ctx(Model) => Model
init! = |flags, ctx| Routes.init!(flags, ctx)

view : View(Model)
view = Routes.view

ops : (Template.Block -> Ctx(Model)), (Template.Block, View(Model) => {}) -> Template(Model)
ops = Routes.ops

at : Str -> Model
at = |url| Routes.start("${url}\n0\n")

# The router's own guard effect (its key "" here), then one for each query: the layout's, then the page's. Its writer token is the cache, as the file names it.
expect TestHost.start(view, at("/route_query")).tasks() == [" ", ">team query"]
expect TestHost.start(view, at("/route_query/users/1")).tasks() == [" ", ">team query", ">root.users query"]
