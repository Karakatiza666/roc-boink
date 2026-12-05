app [Model, init!, view, ops] {
	pf: platform "../../../../platforms/web/main.roc",
	core: "../../../../packages/core/main.roc",
	html: "../../../../packages/html/main.roc",
}

import core.View
import core.Ctx
import core.Template
import Tiny

Model : Tiny.Model

init! : Str, Ctx(Model) => Model
init! = |flags, ctx| Tiny.init!(flags, ctx)

view : View(Model)
view = Tiny.view

ops : (U32 -> Ctx(Model)), (U32, View(Model) => {}) -> Template(Model)
ops = Tiny.ops
