app [Model, main] {
	core: "../../../packages/core/main.roc",
	mobile: "../../../packages/mobile/main.roc",
	pf: platform "../../../platforms/android/main.roc",
}

import core.App
import core.Ctx
import core.Template
import core.View
import Bad

# A2: run.sh checks this app with `--target=ios` and `--target=android`, on the Android
# platform (A3). Bad.boink has a type error.
Model : Bad.Model

main = App.{ init!, view, ops }

init! : Str, Ctx(Model) => Model
init! = |_args, _ctx| { n: 0, label: "" }

view : View(Model)
view = Bad.view

ops : (Template.Block -> Ctx(Model)), (Template.Block, View(Model) => {}) -> Template(Model)
ops = Bad.ops
