app [Model, main] {
	core: "../../../packages/core/main.roc",
	macos: "../../../packages/macos/main.roc",
	pf: platform "../../../platforms/macos/main.roc",
}

import core.App
import core.View
import core.Ctx
import core.Template
import core.TestHost
import Finds

# macOS M10: Finds.roc is boink's module of Finds.boink for the macOS target, with an
# `{#each}` over the value of the short form's `{:then}` part. The expect mounts the
# pending part (the test host runs no task) and checks the render law.
Model : Finds.Model

start : Model
start = { q: "a", picked: 0 }

main = App.{ init!, view, ops }

init! : Str, Ctx(Model) => Model
init! = |_args, _ctx| start

view : View(Model)
view = Finds.view

ops : (Template.Block -> Ctx(Model)), (Template.Block, View(Model) => {}) -> Template(Model)
ops = Finds.ops

expect {
	h = TestHost.start(view, start)
	h.awaits() == ["\"a\""] and h.lawful()
}
