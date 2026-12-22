app [Model, main] {
	core: "../../../packages/core/main.roc",
	mobile: "../../../packages/mobile/main.roc",
	pf: platform "../../../platforms/android/main.roc",
}

import core.App
import core.View
import core.Ctx
import core.Template
import Rec

# A tree of nodes whose component uses itself (docs/STATEFUL_RECURSION_DESIGN.md T2).
Model : Rec.Model

main = App.{ init!, view, ops }

init! : Str, Ctx(Model) => Model
init! = |args, ctx| Rec.init!(args, ctx)

view : View(Model)
view = Rec.view

# The view as template ops: the Android platform takes them (decision D7).
ops : (Template.Block -> Ctx(Model)), (Template.Block, View(Model) => {}) -> Template(Model)
ops = Rec.ops
