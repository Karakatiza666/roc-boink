app [Model, main] {
	pf: platform "../../../platforms/web/main.roc",
	core: "../../../packages/core/main.roc",
	html: "../../../packages/html/main.roc",
}

import core.App
import core.View
import core.Ctx
import core.Template
import EffectComp

# The template app of tests/spec/specs/effect_comp.scm (EF4): an effect in a component, in each row.
Model : EffectComp.Model

main = App.{ init!, view, ops }

init! : Str, Ctx(Model) => Model
init! = |flags, ctx| EffectComp.init!(flags, ctx)

view : View(Model)
view = EffectComp.view

ops : (Template.Block -> Ctx(Model)), (Template.Block, View(Model) => {}) -> Template(Model)
ops = EffectComp.ops
