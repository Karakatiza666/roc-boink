app [Model, main] {
	core: "../../../packages/core/main.roc",
	macos: "../../../packages/macos/main.roc",
	pf: platform "../../../platforms/macos/main.roc",
}

import core.App
import core.View
import core.Ctx
import core.Template exposing [Block]
import Tasks

# Tasks on the Zig scheduler (step M9) as a .boink template on the macOS platform. `boink
# build` compiles Tasks.boink to Tasks.roc in a staged copy (.boink/), then builds the app.
Model : Tasks.Model

main = App.{ init!, view, ops }

init! : Str, Ctx(Model) => Model
init! = |args, ctx| Tasks.init!(args, ctx)

view : View(Model)
view = Tasks.view

# The view as template ops: the macOS platform takes them (decision D7).
ops : (Block -> Ctx(Model)), (Block, View(Model) => {}) -> Template(Model)
ops = Tasks.ops
