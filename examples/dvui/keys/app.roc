app [Model, main] {
	core: "../../../packages/core/main.roc",
	dvui: "../../../packages/dvui/main.roc",
	pf: platform "../../../platforms/dvui/main.roc",
}

import core.App
import core.View
import core.Ctx
import core.Template
import Keys

# Keys as a .boink template on the DVUI platform (`<boink:key>`). `boink build` compiles
# Keys.boink to Keys.roc in a staged copy (.boink/), then builds the app.
Model : Keys.Model

main = App.{ init!, view, ops }

init! : Str, Ctx(Model) => Model
init! = |args, ctx| Keys.init!(args, ctx)

view : View(Model)
view = Keys.view

ops : (Template.Block -> Ctx(Model)), (Template.Block, View(Model) => {}) -> Template(Model)
ops = Keys.ops
