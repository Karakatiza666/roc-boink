app [Model, main] {
	core: "../../../packages/core/main.roc",
	mobile: "../../../packages/mobile/main.roc",
	pf: platform "../../../platforms/android/main.roc",
}

import core.App
import core.View
import core.Ctx
import core.Template
import Value

# A recursive tree built from data with `{@render e}` on the Android platform (docs/RENDER_VALUE_DESIGN.md 8).
Model : Value.Model

main = App.{ init!, view, ops }

init! : Str, Ctx(Model) => Model
init! = |args, ctx| Value.init!(args, ctx)

view : View(Model)
view = Value.view

# The view as template ops: the Android platform takes them (decision D7).
ops : (Template.Block -> Ctx(Model)), (Template.Block, View(Model) => {}) -> Template(Model)
ops = Value.ops
