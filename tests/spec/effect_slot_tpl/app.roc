app [Model, main] {
	pf: platform "../../../platforms/web/main.roc",
	core: "../../../packages/core/main.roc",
	html: "../../../packages/html/main.roc",
}

import core.App
import core.View
import core.Ctx
import core.Template
import EffectSlot

# The template app of tests/spec/specs/effect_slot.scm (EF4b): an effect in slot content.
Model : EffectSlot.Model

main = App.{ init!, view, ops }

init! : Str, Ctx(Model) => Model
init! = |flags, ctx| EffectSlot.init!(flags, ctx)

view : View(Model)
view = EffectSlot.view

ops : (Template.Block -> Ctx(Model)), (Template.Block, View(Model) => {}) -> Template(Model)
ops = EffectSlot.ops
