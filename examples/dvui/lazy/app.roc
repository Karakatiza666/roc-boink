app [Model, main] {
	core: "../../../packages/core/main.roc",
	dvui: "../../../packages/dvui/main.roc",
	pf: platform "../../../platforms/dvui/main.roc",
}

import core.App
import core.View
import core.Ctx
import core.Template
import Rows

# A lazy list as a .boink template on the DVUI platform (docs/dvui/TEMPLATES.md).
# `boink build` compiles Rows.boink to Rows.roc in a staged copy (.boink/), then builds
# the app. On DVUI the host mounts the rows in view of the `scroll` (cull.zig).
Model : Rows.Model

main = App.{ init!, view, ops }

init! : Str, Ctx(Model) => Model
init! = |args, ctx| Rows.init!(args, ctx)

view : View(Model)
view = Rows.view

ops : (Template.Block -> Ctx(Model)), (Template.Block, View(Model) => {}) -> Template(Model)
ops = Rows.ops
