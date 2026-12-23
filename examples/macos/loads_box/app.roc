app [Model, main] {
	core: "../../../packages/core/main.roc",
	macos: "../../../packages/macos/main.roc",
	pf: platform "../../../platforms/macos/main.roc",
}

import core.App
import core.View
import core.Ctx
import core.Template
import Boxed

# The app of specs/box.scm: loads in a `box` and in a `text` (docs/LOAD_DESIGN.md 10).
Model : Boxed.Model

main = App.{ init!, view, ops }

init! : Str, Ctx(Model) => Model
init! = |args, ctx| Boxed.init!(args, ctx)

view : View(Model)
view = Boxed.view

ops : (Template.Block -> Ctx(Model)), (Template.Block, View(Model) => {}) -> Template(Model)
ops = Boxed.ops
