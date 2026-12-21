app [Model, main] {
	core: "../../../packages/core/main.roc",
	mobile: "../../../packages/mobile/main.roc",
	pf: platform "../../../platforms/android/main.roc",
}

import core.App
import core.View
import core.Ctx
import core.Template
import Counter

# The counter on the Android platform (experiments/skip-cross-compile PLAN.md A3). `boink build`
# compiles Counter.boink to Counter.roc in a staged copy (.boink/), then builds the app.
Model : Counter.Model

main = App.{ init!, view, ops }

init! : Str, Ctx(Model) => Model
init! = |args, ctx| Counter.init!(args, ctx)

view : View(Model)
view = Counter.view

# The view as template ops: the Android platform takes them.
ops : (Template.Block -> Ctx(Model)), (Template.Block, View(Model) => {}) -> Template(Model)
ops = Counter.ops
