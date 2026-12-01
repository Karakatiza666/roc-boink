app [Model, init!, ops, view] {
	core: "../../../packages/core/main.roc",
	html: "../../../packages/html/main.roc",
	pf: platform "../../../platforms/web/main.roc",
}

import core.View
import core.Ctx
import core.Template
import Cases

# XS1d: the template route of tests/parity/specs/misplaced_tpl.scm (Cases.boink, written by
# gen.py), on the web and Blitz hosts.
Model : Cases.Model

init! : Str, Ctx(Model) => Model
init! = |flags, ctx| Cases.init!(flags, ctx)

view : View(Model)
view = Cases.view

ops : (U32 -> Ctx(Model)), (U32, View(Model) => {}) -> Template(Model)
ops = Cases.ops
