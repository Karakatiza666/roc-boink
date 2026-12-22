app [Model, main] {
	pf: platform "../../../platforms/web/main.roc",
	core: "../../../packages/core/main.roc",
	html: "../../../packages/html/main.roc",
}

import core.App
import core.View
import core.Ctx
import core.Template
import Moved

# boink check maps a type error in a moved `init!` back to Moved.boink
# (docs/SCRIPT_MODULE_DESIGN.md 4.1, PU1).
Model : Moved.Model

main = App.{ init!, view, ops }

init! : Str, Ctx(Model) => Model
init! = |flags, ctx| Moved.init!(flags, ctx)

view : View(Model)
view = Moved.view

ops : (Template.Block -> Ctx(Model)), (Template.Block, View(Model) => {}) -> Template(Model)
ops = Moved.ops
