app [Model, main] {
	core: "../../../packages/core/main.roc",
	macos: "../../../packages/macos/main.roc",
	pf: platform "../../../platforms/macos/main.roc",
}

import core.App
import core.View
import core.Ctx
import core.Template exposing [Block]
import Focus

# The keyboard focus (M6, M7) as a .boink template on the macOS platform: a windowed list
# whose rows have a field, and plain and Command shortcuts.
Model : Focus.Model

main = App.{ init!, view, ops }

init! : Str, Ctx(Model) => Model
init! = |args, ctx| Focus.init!(args, ctx)

view : View(Model)
view = Focus.view

# The view as template ops: the macOS platform takes them (decision D7).
ops : (Block -> Ctx(Model)), (Block, View(Model) => {}) -> Template(Model)
ops = Focus.ops
