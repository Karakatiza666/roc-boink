app [Model, main] {
	core: "../../../packages/core/main.roc",
	macos: "../../../packages/macos/main.roc",
	pf: platform "../../../platforms/macos/main.roc",
}

import core.App
import core.View
import core.Ctx
import core.Template
import Pulse

# `play:` (K5, docs/KEYFRAMES_DESIGN.md): loops of Core Animation from the first mount, a loop
# with an end, an exit that does not wait for a loop, and Reduce Motion that stops and starts them.
Model : Pulse.Model

main = App.{ init!, view, ops }

init! : Str, Ctx(Model) => Model
init! = |args, ctx| Pulse.init!(args, ctx)

view : View(Model)
view = Pulse.view

# The view as template ops: the macOS platform takes them (decision D7).
ops : (Template.Block -> Ctx(Model)), (Template.Block, View(Model) => {}) -> Template(Model)
ops = Pulse.ops
