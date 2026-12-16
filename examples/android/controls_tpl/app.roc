app [Model, main] {
	core: "../../../packages/core/main.roc",
	mobile: "../../../packages/mobile/main.roc",
	pf: platform "../../../platforms/android/main.roc",
}

import core.App
import core.View
import core.Ctx
import core.Template
import Controls

# The Controls app on the Android platform (experiments/skip-cross-compile PLAN.md A4). `boink build`
# compiles Controls.boink to Controls.roc in a staged copy (.boink/), then builds the app.
Model : Controls.Model

main = App.{ init!, view, ops }

init! : Str, Ctx(Model) => Model
init! = |args, ctx| Controls.init!(args, ctx)

view : View(Model)
view = Controls.view

# The view as template ops: the Android platform takes them.
ops : (Template.Block -> Ctx(Model)), (Template.Block, View(Model) => {}) -> Template(Model)
ops = Controls.ops
