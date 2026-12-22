app [Model, main] {
	pf: platform "../../../platforms/dvui/main.roc",
	core: "../../../packages/core/main.roc",
	dvui: "../../../packages/dvui/main.roc",
}

import core.App
import core.View
import core.Ctx
import core.Template
import core.TestHost
import Finds

# AW6.4: Finds.roc is boink's module of Finds.boink for the DVUI target (run.sh), with an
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
