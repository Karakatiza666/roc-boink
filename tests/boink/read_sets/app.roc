app [Model, main] {
	pf: platform "../../../platforms/web/main.roc",
	core: "../../../packages/core/main.roc",
	html: "../../../packages/html/main.roc",
}

import core.App
import core.View
import core.Ctx
import core.Template
import Sets

# roc check of the golden Sets.roc (tests/spec/read_sets_tpl/Sets.boink, linked): the template of
# tests/spec/specs/read_sets_items.scm and read_sets_nominal.scm (docs/TEMPLATES_DESIGN.md 5.5,
# RS1 and RS2).
Model : Sets.Model

main = App.{ init!, view, ops }

init! : Str, Ctx(Model) => Model
init! = |flags, ctx| Sets.init!(flags, ctx)

view : View(Model)
view = Sets.view

ops : (Template.Block -> Ctx(Model)), (Template.Block, View(Model) => {}) -> Template(Model)
ops = Sets.ops
