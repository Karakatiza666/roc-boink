app [Model, main] {
	pf: platform "../../../platforms/web/main.roc",
	core: "../../../packages/core/main.roc",
	html: "../../../packages/html/main.roc",
}

import core.App
import core.View
import core.Ctx
import core.Template
import EffectKeys

# The template app of tests/spec/specs/effect_keys.scm (EF2): the derived key of a `<boink:effect>`.
Model : EffectKeys.Model

main = App.{ init!, view, ops }

init! : Str, Ctx(Model) => Model
init! = |flags, ctx| EffectKeys.init!(flags, ctx)

view : View(Model)
view = EffectKeys.view

ops : (Template.Block -> Ctx(Model)), (Template.Block, View(Model) => {}) -> Template(Model)
ops = EffectKeys.ops
