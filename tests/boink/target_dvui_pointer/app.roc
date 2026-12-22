app [Model, main] {
	pf: platform "../../../platforms/dvui/main.roc",
	core: "../../../packages/core/main.roc",
	dvui: "../../../packages/dvui/main.roc",
}

import core.App
import core.View
import core.Ctx
import core.Template
import Pointer

# EV5: Pointer.roc is boink's module of Pointer.boink for the DVUI target (run.sh): the typed events become
# `On(...)` holes of the column with the decoders of `core.Input`.
Model : Pointer.Model

main = App.{ init!, view, ops }

init! : Str, Ctx(Model) => Model
init! = |_args, _ctx| { x: 0.0, taps: 0, samples: 0, over: Bool.False, locked: Bool.False }

view : View(Model)
view = Pointer.view

ops : (Template.Block -> Ctx(Model)), (Template.Block, View(Model) => {}) -> Template(Model)
ops = Pointer.ops
