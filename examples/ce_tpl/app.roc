app [Model, main] {
	core: "../../packages/core/main.roc",
	html: "../../packages/html/main.roc",
	pf: platform "../../platforms/web/main.roc",
}

import core.App
import core.View
import core.Ctx
import core.Template
import Ce

# Custom element events in a template (CE1, docs/TEMPLATES_DESIGN.md): `onsl-change` on a
# custom element and on a wrapper `div`, `ondone` (no hyphen) on a custom element, a
# handler modifier, and an element with a shadow root. Run with tests/e2e/ce_tpl_test.roc.
Model : Ce.Model

main = App.{ init!, view, ops }

init! : Str, Ctx(Model) => Model
init! = |flags, ctx| Ce.init!(flags, ctx)

view : View(Model)
view = Ce.view

ops : (Template.Block -> Ctx(Model)), (Template.Block, View(Model) => {}) -> Template(Model)
ops = Ce.ops
