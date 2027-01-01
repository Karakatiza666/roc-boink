app [Model, main] {
	core: "../../../../packages/core/main.roc",
	mobile: "../../../../packages/mobile/main.roc",
	pf: platform "../../../../platforms/android/main.roc",
}

import core.App
import core.View
import core.Ctx
import core.Template
import /lib/ui/Home

# The root template has an element with no closing tag before the tag of the component beside it.
Model : Home.Model

main = App.{ init!, view, ops }

init! : Str, Ctx(Model) => Model
init! = |args, ctx| Home.init!(args, ctx)

view : View(Model)
view = Home.view

# The Android platform takes the view as template ops.
ops : (Template.Block -> Ctx(Model)), (Template.Block, View(Model) => {}) -> Template(Model)
ops = Home.ops
