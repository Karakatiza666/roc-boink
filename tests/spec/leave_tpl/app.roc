app [Model, main] {
	pf: platform "../../../platforms/web/main.roc",
	core: "../../../packages/core/main.roc",
	html: "../../../packages/html/main.roc",
}

import core.App
import core.View
import core.Ctx
import core.Template
import Leave

# The template app of tests/spec/specs/leave.scm (row RT11): `<boink:leave>` on the spec runner,
# the web runner and the Blitz driver.
Model : Leave.Model

main = App.{ init!, view, ops }

init! : Str, Ctx(Model) => Model
init! = |flags, ctx| Leave.init!(flags, ctx)

view : View(Model)
view = Leave.view

ops : (Template.Block -> Ctx(Model)), (Template.Block, View(Model) => {}) -> Template(Model)
ops = Leave.ops
