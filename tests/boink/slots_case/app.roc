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

# Compile check of the goldens Page.roc and Panel.roc (JF7 C4: dynamic slots in a `{:case}`
# of a component's `{#match}`, one of them in an each in the case), and expects on the
# test host.
Model : Page.Model

main = App.{ init!, view }

init! : Str, Ctx(Model) => Model
init! = |_flags, _ctx| start

view : View(Model)
view = Page.view

start : Model
start = { n: 0, p: { st: Shut, rows: [{ id: 1, v: "a" }, { id: 2, v: "b" }] } }

# The case without the slots: no content.
expect {
	h = TestHost.start(view, start)
	t = h.html()
	t.contains("<i class=\"shut\">shut</i>") and !t.contains("class=\"inc\"") and h.lawful()
}

# The case with the slots: `head` reads the payload, `row` the item and the payload.
expect {
	h = TestHost.start(view, start).fire_on("h2", 0, "click", "")
	t = h.html()
	t.contains("<div class=\"body\"><b class=\"t\">t:0</b><ul><li class=\"row\"><button class=\"inc\">at0</button></li><li class=\"row\"><button class=\"inc\">bt0</button></li></ul></div>")
	and h.lawful()
}

# A write in the content of the second row: every content in the case shows it.
expect {
	h = TestHost.start(view, start).fire_on("h2", 0, "click", "").fire_on("button.inc", 1, "click", "")
	t = h.html()
	t.contains("<b class=\"t\">t:1</b>") and t.contains("<button class=\"inc\">at1</button>") and t.contains("<button class=\"inc\">bt1</button>") and h.lawful()
}
