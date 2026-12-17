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
import Delay

# RT14: Delay.roc is boink's module of Delay.boink for the macOS target (the platform line
# picks the macos schema), the macOS twin of tests/spec/specs/await_delay.scm. The expect
# starts with the await shown (the test host runs no task and no timer), checks its key and the
# law, and hides it.
Model : Delay.Model

start : Model
start = { shown: Bool.True, load_ms: 100, n: 0 }

main = App.{ init!, view, ops }

init! : Str, Ctx(Model) => Model
init! = |_args, _ctx| start

view : View(Model)
view = Delay.view

ops : (Template.Block -> Ctx(Model)), (Template.Block, View(Model) => {}) -> Template(Model)
ops = Delay.ops

# Buttons in order: toggle, fast, slow.
expect {
	h0 = TestHost.start(view, start)
	h1 = TestHost.fire_on(h0, "button", 0, "click", "")
	h0.awaits() == ["(100, 0)"] and h0.lawful() and h1.awaits() == [] and h1.lawful()
}
