app [Model, main] {
	core: "../../../../packages/core/main.roc",
	html: "../../../../packages/html/main.roc",
	pf: platform "../../../../platforms/web/main.roc",
}

import core.App
import core.View
import core.Ctx
import core.Template
import Mount

# DF1: `<select>` (tests/blitz/select/mount.scm), one app on the web and Blitz hosts.
Model : Mount.Model

main = App.{ init!, view, ops }

init! : Str, Ctx(Model) => Model
init! = |flags, ctx| Mount.init!(flags, ctx)

view : View(Model)
view = Mount.view

ops : (Template.Block -> Ctx(Model)), (Template.Block, View(Model) => {}) -> Template(Model)
ops = Mount.ops
