app [Model, main] {
	core: "../../../packages/core/main.roc",
	macos: "../../../packages/macos/main.roc",
	pf: platform "../../../platforms/macos/main.roc",
}

import core.App
import core.View
import core.Ctx
import core.Template
import Bulk

# A list of 1,000 rows mounted at once and a bulk change over 64 rows (step M6), as a
# .boink template on the macOS platform.
Model : Bulk.Model

main = App.{ init!, view, ops }

init! : Str, Ctx(Model) => Model
init! = |args, ctx| Bulk.init!(args, ctx)

view : View(Model)
view = Bulk.view

# The view as template ops: the macOS platform takes them (decision D7).
ops : (Template.Block -> Ctx(Model)), (Template.Block, View(Model) => {}) -> Template(Model)
ops = Bulk.ops
