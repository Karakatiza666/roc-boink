app [Model, init!, ops, view] {
	core: "../../../packages/core/main.roc",
	macos: "../../../packages/macos/main.roc",
	pf: platform "../../../platforms/macos/main.roc",
}

import core.View
import core.Ctx
import core.Template
import Ticker

# A ticker (step M3): one `every` subscription while it runs, on the spec runner's fake clock.
Model : Ticker.Model

init! : Str, Ctx(Model) => Model
init! = |args, ctx| Ticker.init!(args, ctx)

view : View(Model)
view = Ticker.view

# The view as template ops: the macOS platform takes them (decision D7).
ops : (U32 -> Ctx(Model)), (U32, View(Model) => {}) -> Template(Model)
ops = Ticker.ops
