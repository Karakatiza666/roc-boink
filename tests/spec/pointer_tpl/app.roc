app [Model, main] {
	pf: platform "../../../platforms/web/main.roc",
	core: "../../../packages/core/main.roc",
	html: "../../../packages/html/main.roc",
}

import core.App
import core.View
import core.Ctx
import core.Template
import Pointer

# The template app of tests/spec/specs/pointer.scm (row EV4): typed pointer events, the hover chain,
# capture and the click order of toggles (G2 to G7) on the spec runner.
Model : Pointer.Model

main = App.{ init!, view, ops }

init! : Str, Ctx(Model) => Model
init! = |flags, ctx| Pointer.init!(flags, ctx)

view : View(Model)
view = Pointer.view

ops : (Template.Block -> Ctx(Model)), (Template.Block, View(Model) => {}) -> Template(Model)
ops = Pointer.ops
