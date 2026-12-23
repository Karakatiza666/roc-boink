app [Model, main] {
	core: "../../../packages/core/main.roc",
	mobile: "../../../packages/mobile/main.roc",
	pf: platform "../../../platforms/android/main.roc",
}

import core.App
import core.View
import core.Ctx
import core.Template
import Groups

# GPU14: the groups of tests/spec/gpu.roc (the shared GPU spec list) on the Android platform, for
# tests/android/gpu.steps (the recording sink) and the items gpu-* of tests/android/device.py.
Model : Groups.Model

main = App.{ init!, view, ops }

init! : Str, Ctx(Model) => Model
init! = |args, ctx| Groups.init!(args, ctx)

view : View(Model)
view = Groups.view

ops : (Template.Block -> Ctx(Model)), (Template.Block, View(Model) => {}) -> Template(Model)
ops = Groups.ops
