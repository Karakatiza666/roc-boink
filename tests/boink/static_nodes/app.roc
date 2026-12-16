app [Model, main] {
	pf: platform "../../../platforms/web/main.roc",
	core: "../../../packages/core/main.roc",
	html: "../../../packages/html/main.roc",
}

import core.App
import core.View
import core.Ctx
import core.Template
import Static

# The template app of tests/spec/specs/static_nodes.scm (row MR2): nodes that read no state, in
# components with no label table, on the spec runner and the web runner.
Model : Static.Model

main = App.{ init!, view, ops }

init! : Str, Ctx(Model) => Model
init! = |flags, ctx| Static.init!(flags, ctx)

view : View(Model)
view = Static.view

ops : (Template.Block -> Ctx(Model)), (Template.Block, View(Model) => {}) -> Template(Model)
ops = Static.ops
