app [Model, init!, view, ops] {
	pf: platform "../../platforms/web/main.roc",
	core: "../../packages/core/main.roc",
	html: "../../packages/html/main.roc",
}

import core.View
import core.Ctx
import core.Template
import Copies

# A Ctx item handler appends in place (tests/e2e/copies_test.roc).
Model : Copies.Model

init! : Str, Ctx(Model) => Model
init! = |args, ctx| Copies.init!(args, ctx)

view : View(Model)
view = Copies.view

ops : (U32 -> Ctx(Model)), (U32, View(Model) => {}) -> Template(Model)
ops = Copies.ops
