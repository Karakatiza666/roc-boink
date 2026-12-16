app [Model, main] {
	pf: platform "../../../platforms/web/main.roc",
	core: "../../../packages/core/main.roc",
	html: "../../../packages/html/main.roc",
}

import core.App
import core.View
import core.Ctx
import core.Template
import Labels

# The template app of tests/spec/specs/item_label.scm and item_label_other.scm
# (docs/BOINK_SIGNALS.md 4.6, SE1): the origin of an item write is the item of its own each,
# not an item of a sibling each.
Model : Labels.Model

main = App.{ init!, view, ops }

init! : Str, Ctx(Model) => Model
init! = |flags, ctx| Labels.init!(flags, ctx)

view : View(Model)
view = Labels.view

ops : (Template.Block -> Ctx(Model)), (Template.Block, View(Model) => {}) -> Template(Model)
ops = Labels.ops
