app [Model, main] {
	core: "../../../packages/core/main.roc",
	mobile: "../../../packages/mobile/main.roc",
	pf: platform "../../../platforms/android/main.roc",
}

import core.App
import core.Ctx
import core.Template
import core.View
import Palette

# A2: run.sh emits Palette.roc with `--target=android` into its work copy and checks this app
# there, on the Android platform (A3).
Model : Palette.Model

main = App.{ init!, view, ops }

init! : Str, Ctx(Model) => Model
init! = |_args, _ctx| { dark: Bool.False }

view : View(Model)
view = Palette.view

ops : (Template.Block -> Ctx(Model)), (Template.Block, View(Model) => {}) -> Template(Model)
ops = Palette.ops
