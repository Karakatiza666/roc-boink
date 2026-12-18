app [Model, main] {
	core: "../../packages/core/main.roc",
	html: "../../packages/html/main.roc",
	pf: platform "../../platforms/web/main.roc",
}

import core.App
import core.View
import core.Ctx
import core.Template
import Effects

# Task nodes (`<boink:effect>`): the web twin of examples/macos/effects_tpl, read by the same
# spec (examples/macos/effects_tpl/specs/effects.scm).
Model : Effects.Model

main = App.{ init!, view, ops }

init! : Str, Ctx(Model) => Model
init! = |args, ctx| Effects.init!(args, ctx)

view : View(Model)
view = Effects.view

ops : (Template.Block -> Ctx(Model)), (Template.Block, View(Model) => {}) -> Template(Model)
ops = Effects.ops
