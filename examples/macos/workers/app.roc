app [Model, main] {
	core: "../../../packages/core/main.roc",
	macos: "../../../packages/macos/main.roc",
	pf: platform "../../../platforms/macos/main.roc",
}

import core.App
import core.View
import core.Ctx
import core.Template
import Workers

# Workers (step M18: Roc jobs on worker threads) as a .boink template on the macOS platform. `boink
# build` compiles Workers.boink to Workers.roc in a staged copy (.boink/), then builds the app.
Model : Workers.Model

main = App.{ init!, view, ops }

init! : Str, Ctx(Model) => Model
init! = |args, ctx| Workers.init!(args, ctx)

view : View(Model)
view = Workers.view

# The view as template ops: the macOS platform takes them (decision D7).
ops : (Template.Block -> Ctx(Model)), (Template.Block, View(Model) => {}) -> Template(Model)
ops = Workers.ops
