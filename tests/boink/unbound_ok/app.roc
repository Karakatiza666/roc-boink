app [Model, init!, view, ops] {
	pf: platform "../../../platforms/web/main.roc",
	core: "../../../packages/core/main.roc",
	html: "../../../packages/html/main.roc",
}

import core.View
import core.Ctx
import core.Template
import Names

# roc check of the golden Names.roc (UB1: names in scope that boink does not report).
Model : Names.Model

init! : Str, Ctx(Model) => Model
init! = |flags, ctx| Names.init!(flags, ctx)

view : View(Model)
view = Names.view

ops : (U32 -> Ctx(Model)), (U32, View(Model) => {}) -> Template(Model)
ops = Names.ops
