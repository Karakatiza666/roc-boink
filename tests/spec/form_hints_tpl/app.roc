app [Model, main] {
	core: "../../../packages/core/main.roc",
	html: "../../../packages/html/main.roc",
	pf: platform "../../../platforms/web/main.roc",
}

import core.App
import core.View
import core.Ctx
import core.Template exposing [Block]
import Hints

# FM9: the template of tests/spec/specs/form_hints.scm (native attributes from form hints).
Model : Hints.Model

main = App.{ init!, view, ops }

init! : Str, Ctx(Model) => Model
init! = |flags, ctx| Hints.init!(flags, ctx)

view : View(Model)
view = Hints.view

ops : (Block -> Ctx(Model)), (Block, View(Model) => {}) -> Template(Model)
ops = Hints.ops
