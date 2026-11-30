app [Model, init!, view, ops] {
	pf: platform "../../platforms/web/main.roc",
	core: "../../packages/core/main.roc",
	html: "../../packages/html/main.roc",
}

import core.View
import core.Ctx
import core.Template
import Effects

# Task nodes (`<boink:effect>`): the web twin of examples/macos/effects_tpl, read by the same
# spec (examples/macos/effects_tpl/specs/effects.scm).
Model : Effects.Model

init! : Str, Ctx(Model) => Model
init! = |args, ctx| Effects.init!(args, ctx)

view : View(Model)
view = Effects.view

ops : (U32 -> Ctx(Model)), (U32, View(Model) => {}) -> Template(Model)
ops = Effects.ops
