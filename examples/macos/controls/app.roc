app [Model, main] {
	core: "../../../packages/core/main.roc",
	macos: "../../../packages/macos/main.roc",
	pf: platform "../../../platforms/macos/main.roc",
}

import core.App
import core.View
import core.Ctx
import core.Template
import Controls

# The controls of the macOS platform, one feature of each after another: `boink build`
# compiles Controls.boink to Controls.roc in a staged copy (.boink/), then builds the app.
Model : Controls.Model

main = App.{ init!, view, ops }

init! : Str, Ctx(Model) => Model
init! = |args, ctx| Controls.init!(args, ctx)

view : View(Model)
view = Controls.view

# The view as template ops: the macOS platform takes them (decision D7).
ops : (Template.Block -> Ctx(Model)), (Template.Block, View(Model) => {}) -> Template(Model)
ops = Controls.ops
