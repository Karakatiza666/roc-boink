app [Model, main] {
	core: "../../../packages/core/main.roc",
	macos: "../../../packages/macos/main.roc",
	pf: platform "../../../platforms/macos/main.roc",
}

import core.App
import core.View
import core.Ctx
import core.Template
import Processes

# Child processes, the environment and open (design 0010) on the macOS platform. `boink
# build` compiles Processes.boink to Processes.roc in a staged copy (.boink/), then builds the app.
Model : Processes.Model

main = App.{ init!, view, ops }

init! : Str, Ctx(Model) => Model
init! = |args, ctx| Processes.init!(args, ctx)

view : View(Model)
view = Processes.view

# The view as template ops: the macOS platform takes them (decision D7).
ops : (Template.Block -> Ctx(Model)), (Template.Block, View(Model) => {}) -> Template(Model)
ops = Processes.ops
