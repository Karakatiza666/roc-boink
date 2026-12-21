app [Model, main] {
	core: "../../../packages/core/main.roc",
	mobile: "../../../packages/mobile/main.roc",
	pf: platform "../../../platforms/android/main.roc",
}

import core.App
import core.View
import core.Ctx
import core.Template
import Fade

# The Fade app on the Android platform (experiments/skip-cross-compile PLAN.md A4). `boink build`
# compiles Fade.boink to Fade.roc in a staged copy (.boink/), then builds the app.
Model : Fade.Model

main = App.{ init!, view, ops }

init! : Str, Ctx(Model) => Model
init! = |args, ctx| Fade.init!(args, ctx)

view : View(Model)
view = Fade.view

# The view as template ops: the Android platform takes them.
ops : (Template.Block -> Ctx(Model)), (Template.Block, View(Model) => {}) -> Template(Model)
ops = Fade.ops
