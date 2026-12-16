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
import Loads

# macOS M10: Loads.roc is boink's module of Loads.boink for the macOS target (the platform
# line picks the macos schema), with op 17 and the settle argument of `ops`. `roc check` on
# the macOS platform: its `ops` settle lowers the part (`Template.settled_await_checked`) and
# hands the table to `Host.settle!`. The expects mount the pending parts (the test host runs
# no task) and check the render law; tests/macos/search.steps runs the tasks and settles.
Model : Loads.Model

start : Model
start = { key: "a", count: 0, retry: 0, other: 0 }

main = App.{ init!, view, ops }

init! : Str, Ctx(Model) => Model
init! = |_args, _ctx| start

view : View(Model)
view = Loads.view

ops : (Template.Block -> Ctx(Model)), (Template.Block, View(Model) => {}) -> Template(Model)
ops = Loads.ops

# Two awaits, pending: the default key (the model name `key`) and the short form's "".
expect {
	h = TestHost.start(view, start)
	h.awaits() == ["\"a\"", ""] and h.lawful()
}

# A write of another field keeps both keys; a new `key` is a new key.
expect {
	h1 = TestHost.fire_on(TestHost.start(view, start), "button", 3, "click", "")
	h2 = TestHost.fire_on(h1, "button", 0, "click", "")
	h1.model().other == 1
		and h1.awaits() == ["\"a\"", ""]
		and h1.lawful()
		and h2.awaits() == ["\"b\"", ""]
		and h2.lawful()
}
