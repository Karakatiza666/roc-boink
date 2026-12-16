app [Model, main] {
	core: "../../../packages/core/main.roc",
	mobile: "../../../packages/mobile/main.roc",
	pf: platform "../../../platforms/android/main.roc",
}

import core.App
import core.View
import core.Ctx
import core.Template
import Search

# The Search app on the Android platform (experiments/skip-cross-compile PLAN.md A6). `boink build`
# compiles Search.boink to Search.roc in a staged copy (.boink/), then builds the app.
Model : Search.Model

main = App.{ init!, view, ops }

init! : Str, Ctx(Model) => Model
init! = |args, ctx| Search.init!(args, ctx)

view : View(Model)
view = Search.view

# The view as template ops: the Android platform takes them.
ops : (Template.Block -> Ctx(Model)), (Template.Block, View(Model) => {}) -> Template(Model)
ops = Search.ops
