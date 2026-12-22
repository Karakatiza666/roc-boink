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
import Lists

# JF5: Lists.roc is boink's module of Lists.boink for the DVUI target (run.sh): `{#match}`
# lowers to a `Switch` of the view. The expects check the writes and the render law;
# match.txt counts the hole calls of each step on the DVUI host.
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

expect {
	h0 = TestHost.start(view, start)
	h1 = TestHost.fire_on(h0, "button#load", 0, "click", "")
	h2 = TestHost.fire_on(h1, "checkbox", 1, "change", "true")
	h3 = TestHost.fire_on(h2, "button.drop", 0, "click", "")
	h4 = TestHost.fire_on(h3, "button#add", 0, "click", "")
	h5 = TestHost.fire_on(h4, "button#fail", 0, "click", "")
	h0.lawful()
		and h1.model().st == Loaded("Tasks", [{ id: 1, label: "a", done: Bool.False }, { id: 2, label: "b", done: Bool.False }, { id: 3, label: "c", done: Bool.False }])
		and h1.lawful()
		and h2.lawful()
		and h3.model().st == Loaded("Tasks", [{ id: 2, label: "b", done: Bool.True }, { id: 3, label: "c", done: Bool.False }])
		and h3.lawful()
		and h4.model().next == 5
		and h4.lawful()
		and h5.model().st == Failed("gave up")
		and h5.model().note == "Tasks"
		and h5.lawful()
}
