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

# Compile check of the goldens Page.roc and Items.roc (JF7 C5: content of a slot in an
# `{#each}` reads the item and a constant of the each, its argument and a field of the app).
Model : Page.Model

start : Model
start = { n: 0, groups: [{ id: 1, tag: "a", it: { items: [{ id: 1, name: "x" }, { id: 2, name: "y" }] } }, { id: 2, tag: "b", it: { items: [{ id: 3, name: "z" }] } }] }

main = App.{ init!, view }

init! : Str, Ctx(Model) => Model
init! = |_flags, _ctx| start

view : View(Model)
view = Page.view

expect {
	h0 = TestHost.start(view, start)
	h1 = TestHost.fire_on(h0, "button.inc", 0, "click", "")
	t = h1.html()
	h0.html().contains("<b class=\"nm\">a:x0</b>")
		and h0.lawful()
		and t.contains("<b class=\"nm\">a:y1</b>")
		and t.contains("<b class=\"nm\">b:z1</b>")
		and h1.lawful()
}
