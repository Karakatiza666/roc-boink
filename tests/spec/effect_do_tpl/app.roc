app [Model, main] {
	pf: platform "../../../platforms/web/main.roc",
	core: "../../../packages/core/main.roc",
	html: "../../../packages/html/main.roc",
}

import core.App
import core.View
import core.Ctx
import core.Template
import EffectDo

# The template app of tests/spec/specs/effect_do.scm (EF3): `<boink:effect do>`.
Model : EffectDo.Model

main = App.{ init!, view, ops }

init! : Str, Ctx(Model) => Model
init! = |flags, ctx| EffectDo.init!(flags, ctx)

view : View(Model)
view = EffectDo.view

ops : (Template.Block -> Ctx(Model)), (Template.Block, View(Model) => {}) -> Template(Model)
ops = EffectDo.ops
