app [Model, main] {
	core: "../../../packages/core/main.roc",
	html: "../../../packages/html/main.roc",
	pf: platform "../../../platforms/web/main.roc",
}

import core.App
import core.View
import core.Ctx
import core.Template
import Typed

# FM10: the template of tests/parity/specs/typed_binds.scm (typed binds), on the web and Blitz hosts.
Model : Typed.Model

main = App.{ init!, view, ops }

init! : Str, Ctx(Model) => Model
init! = |flags, ctx| Typed.init!(flags, ctx)

view : View(Model)
view = Typed.view

ops : (Template.Block -> Ctx(Model)), (Template.Block, View(Model) => {}) -> Template(Model)
ops = Typed.ops
