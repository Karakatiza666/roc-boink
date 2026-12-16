app [Model, main] {
	core: "../../../packages/core/main.roc",
	macos: "../../../packages/macos/main.roc",
	pf: platform "../../../platforms/macos/main.roc",
}

import core.App
import core.View
import core.Ctx
import core.Template exposing [Block]
import FileInspector

# A file inspector (step M13): picked files by handle, their digest, preview and URL, and a saved copy.
Model : FileInspector.Model

main = App.{ init!, view, ops }

init! : Str, Ctx(Model) => Model
init! = |args, ctx| FileInspector.init!(args, ctx)

view : View(Model)
view = FileInspector.view

# The view as template ops: the macOS platform takes them (decision D7).
ops : (Block -> Ctx(Model)), (Block, View(Model) => {}) -> Template(Model)
ops = FileInspector.ops
