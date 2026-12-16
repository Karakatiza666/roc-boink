app [Model, main] {
	core: "../../../packages/core/main.roc",
	macos: "../../../packages/macos/main.roc",
	pf: platform "../../../platforms/macos/main.roc",
}

import core.App
import core.View
import core.Ctx
import core.Template
import Pointer

# The pointer events on the macOS platform (row EV7): a .boink template of the macOS
# platform (docs/BOINK_MACOS_HANDOVER.md 3.1). `boink build` compiles Pointer.boink to
# Pointer.roc in a staged copy (.boink/), then builds the app.
Model : Pointer.Model

main = App.{ init!, view, ops }

init! : Str, Ctx(Model) => Model
init! = |args, ctx| Pointer.init!(args, ctx)

view : View(Model)
view = Pointer.view

# The view as template ops: the macOS platform takes them (decision D7).
ops : (Template.Block -> Ctx(Model)), (Template.Block, View(Model) => {}) -> Template(Model)
ops = Pointer.ops
