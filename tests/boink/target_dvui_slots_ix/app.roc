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
import Page

# C11: Page.roc and Ix.roc are boink's modules of the templates for the DVUI target. The
# spec tests/spec/specs/slots_ix.scm runs it on the DVUI driver: the index of an each over a
# list in a slot argument after a `|shape` write of the component.
Model : Page.Model

main = App.{ init!, view, ops }

init! : Str, Ctx(Model) => Model
init! = |_args, _ctx| { ix: { xs: ["r", "s", "t"] } }

view : View(Model)
view = Page.view

ops : (Template.Block -> Ctx(Model)), (Template.Block, View(Model) => {}) -> Template(Model)
ops = Page.ops

# The `|shape` write `cut`: the items that stay show their new index (the index mark).
expect {
	h = TestHost.start(view, { ix: { xs: ["r", "s", "t"] } }).fire_on("button.cut", 0, "click", "")
	h.html().contains(">0</label><label class=\"xm\">1</label><button") and h.lawful()
}
