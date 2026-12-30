app [Model, main] {
	core: "../../../packages/core/main.roc",
	macos: "../../../packages/macos/main.roc",
	pf: platform "../../../platforms/macos/main.roc",
}

import core.App
import core.View
import core.Ctx
import core.Template
import Table

# A table with columns on the macOS platform (design 0010, mac-controls 3.14, step MC-S18):
# 300 files in a lazy list with a header; a click on a header sorts the rows.
Model : Table.Model

main = App.{ init!, view, ops }

init! : Str, Ctx(Model) => Model
init! = |args, ctx| Table.init!(args, ctx)

view : View(Model)
view = Table.view

# The view as template ops: the macOS platform takes them (decision D7).
ops : (Template.Block -> Ctx(Model)), (Template.Block, View(Model) => {}) -> Template(Model)
ops = Table.ops
