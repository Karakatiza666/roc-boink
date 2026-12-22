app [Model, main] {
	pf: platform "../../../platforms/dvui/main.roc",
	core: "../../../packages/core/main.roc",
	dvui: "../../../packages/dvui/main.roc",
}

import core.App
import core.View
import core.Ctx
import core.Template
import Leave

# Leave.roc is boink's module of Leave.boink for the DVUI target (run.sh). leave.txt is its
# scripted run (zig build dvui-tpl).
Model : Leave.Model

main = App.{ init!, view, ops }

init! : Str, Ctx(Model) => Model
init! = |args, ctx| Leave.init!(args, ctx)

view : View(Model)
view = Leave.view

ops : (Template.Block -> Ctx(Model)), (Template.Block, View(Model) => {}) -> Template(Model)
ops = Leave.ops
