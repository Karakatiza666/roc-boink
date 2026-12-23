app [Model, main] {
	core: "../../../packages/core/main.roc",
	macos: "../../../packages/macos/main.roc",
	pf: platform "../../../platforms/macos/main.roc",
}

import core.App
import core.View
import core.Ctx
import core.Template
import Groups

# GPU15: the groups of tests/spec/gpu.roc (the shared GPU spec list) on the macOS platform, for
# tests/macos/gpu.steps (the Linux sink, and the runner: scripts/macos.sh app gpu),
# gpu-sink.steps (macos-gpu-test) and gpu-nolib.steps (macos-linux-test).
Model : Groups.Model

main = App.{ init!, view, ops }

init! : Str, Ctx(Model) => Model
init! = |args, ctx| Groups.init!(args, ctx)

view : View(Model)
view = Groups.view

ops : (Template.Block -> Ctx(Model)), (Template.Block, View(Model) => {}) -> Template(Model)
ops = Groups.ops
