app [Model, main] {
	core: "../../../packages/core/main.roc",
	mobile: "../../../packages/mobile/main.roc",
	pf: platform "../../../platforms/ios/main.roc",
}

import core.App
import core.View
import core.Ctx
import core.Template
import Counter

# The counter on the iOS platform (docs/MOBILE_DEV_DESIGN.md 3). `boink build`
# compiles Counter.boink to Counter.roc in a staged copy (.boink/), then builds the app.
Model : Counter.Model

main = App.{ init!, view, ops }

init! : Str, Ctx(Model) => Model
init! = |args, ctx| Counter.init!(args, ctx)

view : View(Model)
view = Counter.view

# The view as template ops: the iOS platform takes them.
ops : (Template.Block -> Ctx(Model)), (Template.Block, View(Model) => {}) -> Template(Model)
ops = Counter.ops
