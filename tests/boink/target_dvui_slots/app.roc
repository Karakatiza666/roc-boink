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

# JF7 C5: Page.roc, Card.roc, Mid.roc and Items.roc are boink's modules of the templates for
# the DVUI target (run.sh): a slot is a list of views, or a function of the arguments and
# the env depth. The expects check the content, the fallbacks, the writes and the render
# law; slots.txt counts the hole calls of each step on the DVUI host.
Model : Page.Model

start : Model
start = {
	a: { open: Bool.True },
	b: { open: Bool.True },
	m: { mv: 0, c: { open: Bool.True } },
	it: { items: [{ id: 1, name: "one", tags: ["p", "q"] }, { id: 2, name: "two", tags: ["r"] }] },
	n: 0,
	name: "N",
}

main = App.{ init!, view, ops }

init! : Str, Ctx(Model) => Model
init! = |_args, _ctx| start

view : View(Model)
view = Page.view

ops : (Template.Block -> Ctx(Model)), (Template.Block, View(Model) => {}) -> Template(Model)
ops = Page.ops

# Content in each slot of the first Card, the fallbacks in the second, nested content and a
# forward in Mid, an argument in each row of Items.
expect {
	h = TestHost.start(view, start)
	t = h.html()
	h.lawful()
		and t.contains(">h:N<")
		and t.contains(">B<")
		and !t.contains(">A<")
		and t.contains(">none<")
		and t.contains(">x:N<")
		and t.contains(">m:0<")
		and t.contains(">z:N<")
		and t.contains(">one<")
		and t.contains(">p0<")
		and t.contains(">r0<")
}

# Handlers in content write the names of the place where the content is written: the app's
# `n` (in app content and in a slot with an argument), Mid's `mv` (content in a component).
expect {
	h0 = TestHost.start(view, start)
	h1 = TestHost.fire_on(h0, "button.kinc", 0, "click", "")
	h2 = TestHost.fire_on(h1, "button.up", 1, "click", "")
	h3 = TestHost.fire_on(h2, "button.mi", 0, "click", "")
	h1.model().n == 1
		and h1.lawful()
		and h2.model().n == 11
		and h2.html().contains(">q11<")
		and h2.lawful()
		and h3.model().m.mv == 1
		and h3.html().contains(">m:1<")
		and h3.lawful()
}

# The component closes its `{#if}`: the content in it leaves, and the fallback of an empty
# slot too; a write of the component's list reaches the content through the argument.
expect {
	h0 = TestHost.start(view, start)
	h1 = TestHost.fire_on(h0, "button.tog", 0, "click", "")
	h2 = TestHost.fire_on(h1, "button.tog", 1, "click", "")
	h3 = TestHost.fire_on(h2, "button.ren", 0, "click", "")
	!h1.html().contains(">k:0<")
		and h1.html().contains(">h:N<")
		and h1.lawful()
		and !h2.html().contains(">none<")
		and h2.lawful()
		and h3.html().contains(">two'<")
		and h3.lawful()
}
