app [Model, main] {
	core: "../../../packages/core/main.roc",
	html: "../../../packages/html/main.roc",
	pf: platform "../../../platforms/web/main.roc",
}

import core.App
import core.View
import core.Ctx
import core.Template
import Cancel

# The app of tests/spec/specs/loads_cancel.scm: a first load that is canceled at the root of a
# component.
Model : Cancel.Model

main = App.{ init!, view, ops }

init! : Str, Ctx(Model) => Model
init! = |flags, ctx| Cancel.init!(flags, ctx)

view : View(Model)
view = Cancel.view

ops : (Template.Block -> Ctx(Model)), (Template.Block, View(Model) => {}) -> Template(Model)
ops = Cancel.ops
