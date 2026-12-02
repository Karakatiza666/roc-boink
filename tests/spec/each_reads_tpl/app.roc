app [Model, init!, view, ops] {
	pf: platform "../../../platforms/web/main.roc",
	core: "../../../packages/core/main.roc",
	html: "../../../packages/html/main.roc",
}

import core.View
import core.Ctx
import core.Template
import Reads

# The template app of tests/spec/specs/each_reads.scm (docs/TEMPLATES_DESIGN.md 5.5, EL1): an item
# reads or writes a place that is not under its own item.
Model : Reads.Model

init! : Str, Ctx(Model) => Model
init! = |flags, ctx| Reads.init!(flags, ctx)

view : View(Model)
view = Reads.view

ops : (U32 -> Ctx(Model)), (U32, View(Model) => {}) -> Template(Model)
ops = Reads.ops
