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
import Value

# T2: Value.roc is boink's module of Value.boink for the DVUI target (run.sh). The expects check
# the writes and the render law; value.txt runs the app on the DVUI headless host.
Model : Value.Model

start : Model
start = { depth: 2, width: 2, clicks: 0, armed: Bool.False }

main = App.{ init!, view, ops }

init! : Str, Ctx(Model) => Model
init! = |_args, _ctx| start

view : View(Model)
view = Value.view

ops : (Template.Block -> Ctx(Model)), (Template.Block, View(Model) => {}) -> Template(Model)
ops = Value.ops

expect {
	h0 = TestHost.start(view, start)
	h1 = TestHost.fire_on(h0, "button#deeper", 0, "click", "")
	h2 = TestHost.fire_on(h1, "button#click", 0, "click", "")
	h3 = TestHost.fire_on(h2, "button#arm", 0, "click", "")
	h0.lawful()
		and h1.model().depth == 3
		and h1.lawful()
		and h2.model().clicks == 1
		and h2.lawful()
		and h3.model().armed
		and h3.lawful()
}
