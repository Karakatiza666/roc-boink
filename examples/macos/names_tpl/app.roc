app [Model, main] {
	core: "../../../packages/core/main.roc",
	macos: "../../../packages/macos/main.roc",
	pf: platform "../../../platforms/macos/main.roc",
}

import core.App
import core.View
import core.Ctx
import core.Template exposing [Block]
import Names

# Accessible names (AX4, docs/BOINK_SCHEMA.md 21.4) as a .boink template on the macOS platform.
Model : Names.Model

main = App.{ init!, view, ops }

init! : Str, Ctx(Model) => Model
init! = |args, ctx| Names.init!(args, ctx)

view : View(Model)
view = Names.view

# The view as template ops: the macOS platform takes them (decision D7).
ops : (Block -> Ctx(Model)), (Block, View(Model) => {}) -> Template(Model)
ops = Names.ops
