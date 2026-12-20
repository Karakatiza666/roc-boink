app [Model, main] {
	core: "../../../packages/core/main.roc",
	mobile: "../../../packages/mobile/main.roc",
	pf: platform "../../../platforms/android/main.roc",
}

import core.App
import core.View
import core.Ctx
import core.Template
import Cases

# The cases of the Android player (docs/MOBILE_ANIMATION_DESIGN.md 10.1), for tests/android/anim.py.
Model : Cases.Model

main = App.{ init!, view, ops }

init! : Str, Ctx(Model) => Model
init! = |args, ctx| Cases.init!(args, ctx)

view : View(Model)
view = Cases.view

ops : (Template.Block -> Ctx(Model)), (Template.Block, View(Model) => {}) -> Template(Model)
ops = Cases.ops
