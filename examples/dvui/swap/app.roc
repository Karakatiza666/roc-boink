app [Model, main] {
	core: "../../../packages/core/main.roc",
	dvui: "../../../packages/dvui/main.roc",
	pf: platform "../../../platforms/dvui/main.roc",
}

import core.App
import core.View
import core.Ctx
import core.Template
import Swap

# Edit statements (`rows = rows.swap(0, 1)`, `append`, ...) as a .boink template on the
# DVUI platform (SW1, docs/BOINK_WRITES.md 3.4): the handler reports its edits
# (`Ctx.edit!`), and the engine applies them to the each with no keys call.
Model : Swap.Model

main = App.{ init!, view, ops }

init! : Str, Ctx(Model) => Model
init! = |args, ctx| Swap.init!(args, ctx)

view : View(Model)
view = Swap.view

ops : (Template.Block -> Ctx(Model)), (Template.Block, View(Model) => {}) -> Template(Model)
ops = Swap.ops
