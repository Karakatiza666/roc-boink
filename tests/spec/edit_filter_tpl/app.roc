app [Model, main] {
	pf: platform "../../../platforms/web/main.roc",
	core: "../../../packages/core/main.roc",
	html: "../../../packages/html/main.roc",
}

import core.App
import core.View
import core.Ctx
import core.Template
import EditFilter

# The template app of tests/spec/specs/edit_filter.scm: edit statements on a list that a
# filtered each shows (docs/GUIDE.md, "Writing lists: edit statements").
Model : EditFilter.Model

main = App.{ init!, view, ops }

init! : Str, Ctx(Model) => Model
init! = |flags, ctx| EditFilter.init!(flags, ctx)

view : View(Model)
view = EditFilter.view

ops : (Template.Block -> Ctx(Model)), (Template.Block, View(Model) => {}) -> Template(Model)
ops = EditFilter.ops
