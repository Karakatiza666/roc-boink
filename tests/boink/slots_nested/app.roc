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

# Compile check of the goldens of examples/slots_nested_tpl (JF7 C3: content in component
# parents, forwarding through two components, a component use in content), and expects on
# the test host for the view form (the slot marks as `Keyed`).
Model : Page.Model

main = App.{ init!, view }

init! : Str, Ctx(Model) => Model
init! = |flags, ctx| Page.init!(flags, ctx)

view : View(Model)
view = Page.view

start : Model
start = { name: "N", z: 0, p: { k: 0, md: { mv: 0, c: { open: Bool.True } }, t: { on: Bool.False } }, rows: [{ id: 1, p: { k: 10, md: { mv: 0, c: { open: Bool.True } }, t: { on: Bool.False } } }] }

# P's content and the forwarded app content are in Card's branch, in order: Mid's own
# content, then P's, then the app's.
expect {
	h = TestHost.start(view, start)
	t = h.html()
	t.contains("<hr><u class=\"mm\">0</u><p class=\"kk\">0 N</p>") and t.contains("<b class=\"az\">N</b>") and h.lawful()
}

# A handler in P's content writes P's `k` (not Mid's or Card's state).
expect {
	h = TestHost.start(view, start).fire_on("button.ki", 0, "click", "")
	t = h.html()
	t.contains("<i>1</i>") and t.contains("<p class=\"kk\">1 N</p>") and t.contains("<p class=\"kk\">10 N</p>") and h.lawful()
}

# The item use: its content writes its own row's `k`.
expect {
	h = TestHost.start(view, start).fire_on("button.ki", 1, "click", "")
	t = h.html()
	t.contains("<p class=\"kk\">0 N</p>") and t.contains("<p class=\"kk\">11 N</p>") and h.lawful()
}

# The use of Tag in P's content has P's state `t`.
expect {
	h = TestHost.start(view, start).fire_on("span.tag", 0, "click", "")
	t = h.html()
	t.contains("<span class=\"tag\">N<em>!</em></span>") and h.lawful()
}

# Card closes: the content leaves with its branch.
expect {
	h = TestHost.start(view, start).fire_on("h2", 0, "click", "")
	t = h.html()
	t.contains("<i class=\"shut\">shut</i>") and !t.contains("<p class=\"kk\">0 N</p>") and h.lawful()
}
