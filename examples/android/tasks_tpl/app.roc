app [Model, main] {
	core: "../../../packages/core/main.roc",
	mobile: "../../../packages/mobile/main.roc",
	pf: platform "../../../platforms/android/main.roc",
}

import core.App
import core.View
import core.Ctx
import core.Template
import Tasks

# The Tasks app on the Android platform (experiments/skip-cross-compile PLAN.md A6). `boink build`
# compiles Tasks.boink to Tasks.roc in a staged copy (.boink/), then builds the app.
Model : Tasks.Model

main = App.{ init!, view, ops }

init! : Str, Ctx(Model) => Model
init! = |args, ctx| Tasks.init!(args, ctx)

view : View(Model)
view = Tasks.view

# The view as template ops: the Android platform takes them.
ops : (Template.Block -> Ctx(Model)), (Template.Block, View(Model) => {}) -> Template(Model)
ops = Tasks.ops
