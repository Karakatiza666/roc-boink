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

# Compile check of the goldens Page.roc and Rows.roc (JF7 C4: a slot in a component's
# `{#each}`), and expects on the test host: a write of the parent's state refreshes the
# content in every item (the each watches all).
Model : Page.Model

main = App.{ init!, view }

init! : Str, Ctx(Model) => Model
init! = |_flags, _ctx| start

view : View(Model)
view = Page.view

start : Model
start = { n: 0, rs: { items: ["a", "b"] } }

expect {
	h = TestHost.start(view, start)
	t = h.html()
	t.contains("<li class=\"r\">a:<b class=\"n\">0</b>") and t.contains("<li class=\"r\">b:<b class=\"n\">0</b>") and h.lawful()
}

# A write outside the use: both items show it.
expect {
	h = TestHost.start(view, start).fire_on("button.inc", 0, "click", "")
	t = h.html()
	t.contains("<li class=\"r\">a:<b class=\"n\">1</b>") and t.contains("<li class=\"r\">b:<b class=\"n\">1</b>") and h.lawful()
}

# A handler in the content of the second item: both items show it.
expect {
	h = TestHost.start(view, start).fire_on("button.in", 1, "click", "")
	t = h.html()
	t.contains("<li class=\"r\">a:<b class=\"n\">10</b>") and t.contains("<li class=\"r\">b:<b class=\"n\">10</b>") and h.lawful()
}
