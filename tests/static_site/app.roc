app [Model, main] {
	core: "../../packages/core/main.roc",
	html: "../../packages/html/main.roc",
	pf: platform "../../platforms/web/main.roc",
}

import core.App
import core.Ctx
import core.Template
import core.View
import Routes

# The app of tests/e2e/static_site.mjs (docs/design/static-export-design.md, package E3): a routed app
# whose templates write `data-boink-static` by hand on empty elements, as the compiler will for
# `.export`. The test completes the HTML files.
Model : Routes.Model

main = App.{ init!, view, ops }

init! : Str, Ctx(Model) => Model
init! = |flags, ctx| Routes.init!(flags, ctx)

view : View(Model)
view = Routes.view

ops : (Template.Block -> Ctx(Model)), (Template.Block, View(Model) => {}) -> Template(Model)
ops = Routes.ops
