app [Model, main] {
	pf: platform "../../../platforms/web/main.roc",
	core: "../../../packages/core/main.roc",
	html: "../../../packages/html/main.roc",
}

import core.App
import core.View
import core.Ctx
import core.TestHost
import Page

# Compile check of the goldens (CB1: named binds at the root, in an each, in a component in
# a component, and in the slot content of a component parent), and expects on the test host.
Model : Page.Model

main = App.{ init!, view }

init! : Str, Ctx(Model) => Model
init! = |_flags, _ctx| start

view : View(Model)
view = Page.view

start : Model
start = {
	top: 1,
	memo: "m",
	items: [{ id: 1, n: 10, note: "a" }, { id: 2, n: 20, note: "b" }],
	list: [{ id: 1, name: "p", tags: ["x", "y"] }],
	hits: 0,
}

# Each use reads its own binds.
expect {
	h = TestHost.start(view, start)
	t = h.html()
	t.contains("<b class=\"n\">top:1</b><i class=\"note\">m</i>")
	and t.contains("<b class=\"n\">a:10</b><i class=\"note\">a</i>")
	and t.contains("<b class=\"n\">b:20</b><i class=\"note\">b</i>")
	and t.contains("<em class=\"nm\">p</em><sup class=\"ix\">0</sup><i class=\"t\">x0</i><i class=\"t\">y1</i><s class=\"hits\">0</s>")
	and h.lawful()
}

# A write through a bind in an item changes that item only.
expect {
	h = TestHost.start(view, start).fire_on("button.inc", 2, "click", "")
	t = h.html()
	t.contains("<b class=\"n\">top:1</b>") and t.contains("<b class=\"n\">a:10</b>") and t.contains("<b class=\"n\">b:21</b>") and h.lawful()
}

# The inner component writes the outer bind it is bound to.
expect {
	h = TestHost.start(view, start).fire_on("button.dbl", 0, "click", "")
	t = h.html()
	t.contains("<b class=\"n\">top:2</b>") and t.contains("<span class=\"v\">2") and h.lawful()
}

# Slot content writes a bind of its owner.
expect {
	h = TestHost.start(view, start).fire_on("button.hit", 0, "click", "")
	h.html().contains("<s class=\"hits\">1</s>") and h.lawful()
}
