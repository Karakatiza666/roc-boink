app [Model, main] {
	pf: platform "../../../platforms/web/main.roc",
	core: "../../../packages/core/main.roc",
	html: "../../../packages/html/main.roc",
}

import core.App
import core.View
import core.Ctx
import core.Template
import Groups

# The template app of tests/spec/specs/each_iter.scm (docs/TEMPLATES_DESIGN.md 5.12a, IT2):
# derives of iterated eaches in the op list.
Model : Groups.Model

main = App.{ init!, view, ops }

init! : Str, Ctx(Model) => Model
init! = |flags, ctx| Groups.init!(flags, ctx)

view : View(Model)
view = Groups.view

ops : (Template.Block -> Ctx(Model)), (Template.Block, View(Model) => {}) -> Template(Model)
ops = Groups.ops
