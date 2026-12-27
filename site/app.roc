app [Model, main] {
	core: "../packages/core/main.roc",
	html: "../packages/html/main.roc",
	pf: platform "../platforms/web/release.roc",
}

import core.App
import core.View
import core.Ctx
import core.Template
import Routes

# The documentation site of Boink. How it is made: README.md.
Model : Routes.Model

main = App.{ init!, view, ops }

init! : Str, Ctx(Model) => Model
init! = |flags, ctx| Routes.init!(flags, ctx)

view : View(Model)
view = Routes.view

ops : (Template.Block -> Ctx(Model)), (Template.Block, View(Model) => {}) -> Template(Model)
ops = Routes.ops
