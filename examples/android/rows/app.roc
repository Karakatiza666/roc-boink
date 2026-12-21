app [Model, main] {
	core: "../../../packages/core/main.roc",
	mobile: "../../../packages/mobile/main.roc",
	pf: platform "../../../platforms/android/main.roc",
}

import core.App
import core.View
import core.Ctx
import core.Template
import Rows

# The Rows app on the Android platform (experiments/skip-cross-compile PLAN.md A4). `boink build`
# compiles Rows.boink to Rows.roc in a staged copy (.boink/), then builds the app.
Model : Rows.Model

main = App.{ init!, view, ops }

init! : Str, Ctx(Model) => Model
init! = |args, ctx| Rows.init!(args, ctx)

view : View(Model)
view = Rows.view

# The view as template ops: the Android platform takes them.
ops : (Template.Block -> Ctx(Model)), (Template.Block, View(Model) => {}) -> Template(Model)
ops = Rows.ops
