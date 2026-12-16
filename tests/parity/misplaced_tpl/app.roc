app [Model, main] {
	core: "../../../packages/core/main.roc",
	html: "../../../packages/html/main.roc",
	pf: platform "../../../platforms/web/main.roc",
}

import core.App
import core.View
import core.Ctx
import core.Template
import Cases

# XS1d: the template route of tests/parity/specs/misplaced_tpl.scm (Cases.boink, written by
# gen.py), on the web and Blitz hosts.
Model : Cases.Model

main = App.{ init!, view, ops }

init! : Str, Ctx(Model) => Model
init! = |flags, ctx| Cases.init!(flags, ctx)

view : View(Model)
view = Cases.view

ops : (Template.Block -> Ctx(Model)), (Template.Block, View(Model) => {}) -> Template(Model)
ops = Cases.ops
