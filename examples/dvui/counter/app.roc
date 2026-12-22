app [Model, main] {
	core: "../../../packages/core/main.roc",
	dvui: "../../../packages/dvui/main.roc",
	pf: platform "../../../platforms/dvui/main.roc",
}

import core.App
import core.View
import core.Ctx
import core.Template
import Counter

# The counter as a .boink template on the DVUI platform (docs/dvui/TEMPLATES.md).
# `boink build` compiles Counter.boink to Counter.roc in a staged copy (.boink/), then
# builds the app; the platform draws from `ops`, the op list of the template.
Model : Counter.Model

main = App.{ init!, view, ops }

init! : Str, Ctx(Model) => Model
init! = |args, ctx| Counter.init!(args, ctx)

view : View(Model)
view = Counter.view

ops : (Template.Block -> Ctx(Model)), (Template.Block, View(Model) => {}) -> Template(Model)
ops = Counter.ops
