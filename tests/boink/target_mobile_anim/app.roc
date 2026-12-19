app [Model, main] {
	core: "../../../packages/core/main.roc",
	mobile: "../../../packages/mobile/main.roc",
	pf: platform "../../../platforms/android/main.roc",
}

import core.App
import core.Ctx
import core.Template
import core.View
import Shared

# AN4: Shared.roc is boink's module of Shared.boink for the android and ios targets (run.sh).
# The Android platform checks the module: a wrong kind, call or encoder name in
# packages/mobile/boink.zon fails here.
Model : Shared.Model

main = App.{ init!, view, ops }

init! : Str, Ctx(Model) => Model
init! = |_args, _ctx| { open: Bool.False, items: [{ id: 1, title: "a" }, { id: 2, title: "b" }] }

view : View(Model)
view = Shared.view

ops : (Template.Block -> Ctx(Model)), (Template.Block, View(Model) => {}) -> Template(Model)
ops = Shared.ops
