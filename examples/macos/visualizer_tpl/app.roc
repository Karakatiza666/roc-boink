app [Model, main] {
	core: "../../../packages/core/main.roc",
	macos: "../../../packages/macos/main.roc",
	pf: platform "../../../platforms/macos/main.roc",
}

import core.App
import core.View
import core.Ctx
import core.Template exposing [Block]
import Visualizer

# The visualizer of roc-native-macos (examples/visualizer) as a .boink template on the macOS
# platform (step M19): drawing surfaces, native sources, a trail and an overlay.
Model : Visualizer.Model

main = App.{ init!, view, ops }

init! : Str, Ctx(Model) => Model
init! = |args, ctx| Visualizer.init!(args, ctx)

view : View(Model)
view = Visualizer.view

# The view as template ops: the macOS platform takes them (decision D7).
ops : (Block -> Ctx(Model)), (Block, View(Model) => {}) -> Template(Model)
ops = Visualizer.ops
