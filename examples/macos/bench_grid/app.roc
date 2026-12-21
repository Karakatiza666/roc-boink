app [Model, main] {
	core: "../../../packages/core/main.roc",
	macos: "../../../packages/macos/main.roc",
	pf: platform "../../../platforms/macos/main.roc",
}

import core.App
import core.View
import core.Ctx
import core.Template
import Grid

# The grid benchmark (step M17, docs/BOINK_MACOS_HANDOVER.md 3.3): 10,000 small boxes in 100
# stacks, hot while the pointer is over them. Its specs count the AppKit work of the mount and
# of a hover.
Model : Grid.Model

main = App.{ init!, view, ops }

init! : Str, Ctx(Model) => Model
init! = |args, ctx| Grid.init!(args, ctx)

view : View(Model)
view = Grid.view

# The view as template ops: the macOS platform takes them (decision D7).
ops : (Template.Block -> Ctx(Model)), (Template.Block, View(Model) => {}) -> Template(Model)
ops = Grid.ops
