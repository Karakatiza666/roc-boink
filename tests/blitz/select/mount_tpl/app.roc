app [Model, init!, ops, view] {
	core: "../../../../packages/core/main.roc",
	html: "../../../../packages/html/main.roc",
	pf: platform "../../../../platforms/web/main.roc",
}

import core.View
import core.Ctx
import core.Template
import Mount

# DF1: `<select>` (tests/blitz/select/mount.scm), one app on the web and Blitz hosts.
Model : Mount.Model

init! : Str, Ctx(Model) => Model
init! = |flags, ctx| Mount.init!(flags, ctx)

view : View(Model)
view = Mount.view

ops : (U32 -> Ctx(Model)), (U32, View(Model) => {}) -> Template(Model)
ops = Mount.ops
