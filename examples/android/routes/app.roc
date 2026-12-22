app [Model, main] {
	core: "../../../packages/core/main.roc",
	mobile: "../../../packages/mobile/main.roc",
	pf: platform "../../../platforms/android/main.roc",
}

import core.App
import core.View
import core.Ctx
import core.Template
import Routes

# A routed Android app with the native stack: `boink build` makes `Route.roc` and the router
# template `Routes` from routes/. Each open page is a screen with a bar (its `<boink:title>` and a
# Back arrow), and the page below a screen keeps its state. The system Back goes one screen back.
# A post with a draft holds it (`<boink:leave>`): post 3 opens with one. See GUIDE "The native stack".
Model : Routes.Model

main = App.{ init!, view, ops }

init! : Str, Ctx(Model) => Model
init! = |flags, ctx| Routes.init!(if (flags == "") "/" else flags, ctx)

view : View(Model)
view = Routes.view

ops : (Template.Block -> Ctx(Model)), (Template.Block, View(Model) => {}) -> Template(Model)
ops = Routes.ops
