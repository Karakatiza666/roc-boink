app [Model, init!, view, ops] {
	pf: platform "../../../platforms/web/main.roc",
	core: "../../../packages/core/main.roc",
	html: "../../../packages/html/main.roc",
}

import core.View
import core.Ctx
import core.Template
import Arms

# roc check of the golden Arms.roc (LX1).
Model : Arms.Model

init! : Str, Ctx(Model) => Model
init! = |flags, ctx| Arms.init!(flags, ctx)

view : View(Model)
view = Arms.view

ops : (U32 -> Ctx(Model)), (U32, View(Model) => {}) -> Template(Model)
ops = Arms.ops
