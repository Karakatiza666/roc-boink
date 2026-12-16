app [Model, main] {
	core: "../../../packages/core/main.roc",
	macos: "../../../packages/macos/main.roc",
	pf: platform "../../../platforms/macos/main.roc",
}

import core.App
import core.View
import core.Ctx
import core.Template exposing [Block]
import Appearance

# The system appearance (step M20a): a `media` subscription for prefers-color-scheme.
Model : Appearance.Model

main = App.{ init!, view, ops }

init! : Str, Ctx(Model) => Model
init! = |args, ctx| Appearance.init!(args, ctx)

view : View(Model)
view = Appearance.view

# The view as template ops: the macOS platform takes them (decision D7).
ops : (Block -> Ctx(Model)), (Block, View(Model) => {}) -> Template(Model)
ops = Appearance.ops
