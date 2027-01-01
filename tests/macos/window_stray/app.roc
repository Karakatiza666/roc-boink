app [Model, main] {
	core: "../../../packages/core/main.roc",
	macos: "../../../packages/macos/main.roc",
	pf: platform "../../../platforms/macos/main.roc",
}

import core.App
import core.View
import core.Ctx
import core.Template
import Stray

# MS-W2: while a `<window>` is mounted, a view outside every window is a host stop that names it
# (tests/macos/window_stray.steps).
Model : Stray.Model

main = App.{ init!, view, ops }

init! : Str, Ctx(Model) => Model
init! = |args, ctx| Stray.init!(args, ctx)

view : View(Model)
view = Stray.view

ops : (Template.Block -> Ctx(Model)), (Template.Block, View(Model) => {}) -> Template(Model)
ops = Stray.ops
