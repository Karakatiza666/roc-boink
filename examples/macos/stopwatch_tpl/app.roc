app [Model, main] {
	core: "../../../packages/core/main.roc",
	macos: "../../../packages/macos/main.roc",
	pf: platform "../../../platforms/macos/main.roc",
}

import core.App
import core.View
import core.Ctx
import core.Template
import Stopwatch

# A stopwatch (step M11): laps kept in the app's store (`Ctx.storage_set!`), so a reload keeps them.
Model : Stopwatch.Model

main = App.{ init!, view, ops }

init! : Str, Ctx(Model) => Model
init! = |args, ctx| Stopwatch.init!(args, ctx)

view : View(Model)
view = Stopwatch.view

# The view as template ops: the macOS platform takes them (decision D7).
ops : (U32 -> Ctx(Model)), (U32, View(Model) => {}) -> Template(Model)
ops = Stopwatch.ops
