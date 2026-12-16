app [Model, main] {
	core: "../../../packages/core/main.roc",
	macos: "../../../packages/macos/main.roc",
	pf: platform "../../../platforms/macos/main.roc",
}

import core.App
import core.View
import core.Ctx
import core.Template
import Rows

# The rows benchmark (step M17, docs/BOINK_MACOS_HANDOVER.md 3.3): a table of 1,000 rows
# that Create, Replace, Update, Swap, Remove, Clear and the filter change, and a windowed
# table of 100,000 rows. Its specs count the AppKit work of each.
Model : Rows.Model

main = App.{ init!, view, ops }

init! : Str, Ctx(Model) => Model
init! = |args, ctx| Rows.init!(args, ctx)

view : View(Model)
view = Rows.view

# The view as template ops: the macOS platform takes them (decision D7).
ops : (Template.Block -> Ctx(Model)), (Template.Block, View(Model) => {}) -> Template(Model)
ops = Rows.ops
