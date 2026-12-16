app [Model, main] {
	pf: platform "../../../platforms/web/main.roc",
	core: "../../../packages/core/main.roc",
	html: "../../../packages/html/main.roc",
}

import core.App
import core.View
import core.Ctx
import core.Template
import Title

# The template app of tests/spec/specs/title.scm (row RT10): `<boink:title>` on the spec runner,
# the web runner and the Blitz driver.
Model : Title.Model

main = App.{ init!, view, ops }

init! : Str, Ctx(Model) => Model
init! = |flags, ctx| Title.init!(flags, ctx)

view : View(Model)
view = Title.view

ops : (Template.Block -> Ctx(Model)), (Template.Block, View(Model) => {}) -> Template(Model)
ops = Title.ops
