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
import Page

# JF7 C5: Page.roc, Card.roc, Mid.roc and Items.roc are boink's modules of the templates for
# the macOS target (the platform line picks the macos schema): slots in the op list and in
# the view. The expects check the content, the fallbacks, the writes and the render law.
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

expect {
	h = TestHost.start(view, start)
	t = h.html()
	h.lawful()
		and t.contains("h:N")
		and t.contains("none")
		and t.contains("x:N")
		and t.contains("m:0")
		and t.contains("z:N")
		and t.contains("p0")
}

# Buttons in order: inc, name, then Card a (toggle, k), Card b (toggle), Mid (toggle, m),
# Items (up, up, ren).
expect {
	h0 = TestHost.start(view, start)
	h1 = TestHost.fire_on(h0, "button", 3, "click", "")
	h2 = TestHost.fire_on(h1, "button", 6, "click", "")
	h3 = TestHost.fire_on(h2, "button", 8, "click", "")
	h4 = TestHost.fire_on(h3, "button", 2, "click", "")
	h5 = TestHost.fire_on(h4, "button", 3, "click", "")
	h1.model().n == 1
		and h1.lawful()
		and h2.model().m.mv == 1
		and h2.lawful()
		and h3.model().n == 11
		and h3.lawful()
		and !h4.model().a.open
		and h4.lawful()
		and !h5.model().b.open
		and h5.lawful()
}
