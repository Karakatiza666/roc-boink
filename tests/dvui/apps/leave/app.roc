app [Model, main] {
	core: "../../../../packages/core/main.roc",
	dvui: "../../../../packages/dvui/main.roc",
	pf: platform "../../../../platforms/dvui/main.roc",
}

import core.App
import core.View
import core.Ctx
import core.Template
import Leave

# The DVUI template app of tests/dvui/scripts/leave.scm.
Model : Leave.Model

main = App.{ init!, view, ops }

init! : Str, Ctx(Model) => Model
init! = |args, ctx| Leave.init!(args, ctx)

view : View(Model)
view = Leave.view

ops : (Template.Block -> Ctx(Model)), (Template.Block, View(Model) => {}) -> Template(Model)
ops = Leave.ops
