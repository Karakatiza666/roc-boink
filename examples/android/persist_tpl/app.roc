app [Model, main] {
	core: "../../../packages/core/main.roc",
	mobile: "../../../packages/mobile/main.roc",
	pf: platform "../../../platforms/android/main.roc",
}

import core.App
import core.View
import core.Ctx
import core.Template
import Persist

# The persist app on the Android platform (AD5). `boink build`
# compiles Persist.boink to Persist.roc in a staged copy (.boink/), then builds the app.
Model : Persist.Model

main = App.{ init!, view, ops }

init! : Str, Ctx(Model) => Model
init! = |args, ctx| Persist.init!(args, ctx)

view : View(Model)
view = Persist.view

# The view as template ops: the Android platform takes them.
ops : (Template.Block -> Ctx(Model)), (Template.Block, View(Model) => {}) -> Template(Model)
ops = Persist.ops
