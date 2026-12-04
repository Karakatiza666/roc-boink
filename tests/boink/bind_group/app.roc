app [Model, init!, view, ops] {
	pf: platform "../../../platforms/web/main.roc",
	core: "../../../packages/core/main.roc",
	html: "../../../packages/html/main.roc",
}

import core.View
import core.Ctx
import core.Template
import Group

# roc check of the golden Group.roc (bind:group, docs/BOINK_SCHEMA.md 16.9).
Model : Group.Model

init! : Str, Ctx(Model) => Model
init! = |flags, ctx| Group.init!(flags, ctx)

view : View(Model)
view = Group.view

ops : (U32 -> Ctx(Model)), (U32, View(Model) => {}) -> Template(Model)
ops = Group.ops
