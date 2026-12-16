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
import Lists

# JF5: Lists.roc is boink's module of Lists.boink for the macOS target (the platform line
# picks the macos schema): `{#match}` as a switch in the op list, with the payload
# accessors and updaters. The expects check the writes and the render law.
Model : Lists.Model

start : Model
start = { st: Loading, note: "", next: 4 }

main = App.{ init!, view, ops }

init! : Str, Ctx(Model) => Model
init! = |_args, _ctx| start

view : View(Model)
view = Lists.view

ops : (Template.Block -> Ctx(Model)), (Template.Block, View(Model) => {}) -> Template(Model)
ops = Lists.ops

# Buttons in order: load, add, fail, then the drop button of each row.
expect {
	h0 = TestHost.start(view, start)
	h1 = TestHost.fire_on(h0, "button", 0, "click", "")
	h2 = TestHost.fire_on(h1, "checkbox", 1, "change", "true")
	h3 = TestHost.fire_on(h2, "button", 3, "click", "")
	h4 = TestHost.fire_on(h3, "button", 1, "click", "")
	h5 = TestHost.fire_on(h4, "button", 2, "click", "")
	h0.lawful()
		and h1.lawful()
		and h3.model().st == Loaded("Tasks", [{ id: 2, label: "b", done: Bool.True }, { id: 3, label: "c", done: Bool.False }])
		and h3.lawful()
		and h4.model().next == 5
		and h4.lawful()
		and h5.model().st == Failed("gave up")
		and h5.model().note == "Tasks"
		and h5.lawful()
}
