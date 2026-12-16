app [Model, main] {
	pf: platform "../../../platforms/web/main.roc",
	core: "../../../packages/core/main.roc",
	html: "../../../packages/html/main.roc",
}

import core.App
import core.View
import core.Ctx
import core.Template
import Nest

# The template app of tests/spec/specs/each_reads_nest.scm (docs/TEMPLATES_DESIGN.md 5.5, EL1): an item
# reads or writes a place that is not under its own item.
Model : Nest.Model

main = App.{ init!, view, ops }

init! : Str, Ctx(Model) => Model
init! = |flags, ctx| Nest.init!(flags, ctx)

view : View(Model)
view = Nest.view

ops : (Template.Block -> Ctx(Model)), (Template.Block, View(Model) => {}) -> Template(Model)
ops = Nest.ops
