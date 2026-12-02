app [Model, init!, view, ops] {
	pf: platform "../../../platforms/web/main.roc",
	core: "../../../packages/core/main.roc",
	html: "../../../packages/html/main.roc",
}

import core.View
import core.Ctx
import core.Template
import Comments

# roc check of the golden Comments.roc (KC1).
Model : Comments.Model

init! : Str, Ctx(Model) => Model
init! = |flags, ctx| Comments.init!(flags, ctx)

view : View(Model)
view = Comments.view

ops : (U32 -> Ctx(Model)), (U32, View(Model) => {}) -> Template(Model)
ops = Comments.ops
