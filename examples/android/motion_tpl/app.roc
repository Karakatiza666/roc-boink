app [Model, main] {
	core: "../../../packages/core/main.roc",
	mobile: "../../../packages/mobile/main.roc",
	pf: platform "../../../platforms/android/main.roc",
}

import core.App
import core.View
import core.Ctx
import core.Template
import Motion

# The Motion app on the Android platform. `boink build`
# compiles Motion.boink to Motion.roc in a staged copy (.boink/), then builds the app.
Model : Motion.Model

main = App.{ init!, view, ops }

init! : Str, Ctx(Model) => Model
init! = |args, ctx| Motion.init!(args, ctx)

view : View(Model)
view = Motion.view

# The view as template ops: the Android platform takes them.
ops : (Template.Block -> Ctx(Model)), (Template.Block, View(Model) => {}) -> Template(Model)
ops = Motion.ops
