app [Model, main] {
	pf: platform "../../../platforms/dvui/main.roc",
	core: "../../../packages/core/main.roc",
	dvui: "../../../packages/dvui/main.roc",
}

import core.App
import core.View
import core.Ctx
import core.Template
import Typed

# T7: Typed.roc is boink's module of Typed.boink for the DVUI target (run.sh).
Model : Typed.Model

main = App.{ init!, view, ops }

init! : Str, Ctx(Model) => Model
init! = |_args, _ctx| { wide: Bool.False, w: Fill, open: Bool.True }

view : View(Model)
view = Typed.view

ops : (Template.Block -> Ctx(Model)), (Template.Block, View(Model) => {}) -> Template(Model)
ops = Typed.ops
