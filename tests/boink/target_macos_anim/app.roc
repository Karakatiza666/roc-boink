app [Model, main] {
	core: "../../../packages/core/main.roc",
	macos: "../../../packages/macos/main.roc",
	pf: platform "../../../platforms/macos/main.roc",
}

import core.App
import core.View
import core.Ctx
import core.Template
import Anims

# T18b: Anims.roc is boink's module of Anims.boink for the macOS target (run.sh). The app checks
# on the macOS platform, which takes the op list.
Model : Anims.Model

main = App.{ init!, view, ops }

init! : Str, Ctx(Model) => Model
init! = |args, ctx| Anims.init!(args, ctx)

view : View(Model)
view = Anims.view

ops : (Template.Block -> Ctx(Model)), (Template.Block, View(Model) => {}) -> Template(Model)
ops = Anims.ops
