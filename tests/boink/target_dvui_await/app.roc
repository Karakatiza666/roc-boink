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
import Loads

# AW6.1a: Loads.roc is boink's module of Loads.boink for the DVUI target (run.sh), with
# `Await` in its view and the labels of each settled part. The expects mount the pending
# parts (the test host runs no task) and check the render law; loads.txt runs the tasks,
# the settles and the hole calls on the DVUI host.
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
	h1 = TestHost.fire_on(TestHost.start(view, start), "#other", 0, "click", "")
	h2 = TestHost.fire_on(h1, "#b", 0, "click", "")
	h1.model().other == 1
		and h1.awaits() == ["\"a\"", ""]
		and h1.lawful()
		and h2.awaits() == ["\"b\"", ""]
		and h2.lawful()
}
