app [Model, main] {
	core: "../../../packages/core/main.roc",
	dvui: "../../../packages/dvui/main.roc",
	pf: platform "../../../platforms/dvui/main.roc",
}

import core.App
import core.View
import core.Ctx
import core.Template
import Groups

# The groups of tests/spec/gpu.roc on the DVUI platform (the shared GPU specs, gpu_kinds.scm and others).
Model : Groups.Model

main = App.{ init!, view, ops }

init! : Str, Ctx(Model) => Model
init! = |args, ctx| Groups.init!(args, ctx)

view : View(Model)
view = Groups.view

# The view as template ops: the release flavor of the DVUI platform takes them.
ops : (Template.Block -> Ctx(Model)), (Template.Block, View(Model) => {}) -> Template(Model)
ops = Groups.ops
