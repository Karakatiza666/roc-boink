app [Model, main] {
	core: "../../../packages/core/main.roc",
	mobile: "../../../packages/mobile/main.roc",
	pf: platform "../../../platforms/android/main.roc",
}

import core.App
import core.Ctx
import core.Template
import core.View
import Loads

# A6: Loads.roc is boink's module of Loads.boink for the android and ios targets (run.sh).
# The Android platform checks the module: the await parts and the task node type-check there.
Model : Loads.Model

main = App.{ init!, view, ops }

init! : Str, Ctx(Model) => Model
init! = |_args, _ctx| { query: "a", ticks: 0 }

view : View(Model)
view = Loads.view

ops : (Template.Block -> Ctx(Model)), (Template.Block, View(Model) => {}) -> Template(Model)
ops = Loads.ops
