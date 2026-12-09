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

# Compile check of the goldens Page.roc and Panel.roc (JF7: a slot render and a fallback in
# a `{:case}` of a component's `{#match}`), and expects on the test host.
Model : Page.Model

main = App.{ init!, view }

init! : Str, Ctx(Model) => Model
init! = |_flags, _ctx| start

view : View(Model)
view = Page.view

start : Model
start = { n: 0, p: { st: Shut } }

# The case without the slot: no content.
expect {
	h = TestHost.start(view, start)
	t = h.html()
	t.contains("<i class=\"shut\">shut</i>") and !t.contains("class=\"inc\"") and h.lawful()
}

# The case with the slot: the content, and the fallback of the slot the use does not give.
expect {
	h = TestHost.start(view, start).fire_on("h2", 0, "click", "")
	t = h.html()
	t.contains("<div class=\"body\"><b class=\"t\">t</b><button class=\"inc\">0</button><u class=\"fb\">none</u></div>") and h.lawful()
}

# A write in the content, in the case.
expect {
	h = TestHost.start(view, start).fire_on("h2", 0, "click", "").fire_on("button.inc", 0, "click", "")
	t = h.html()
	t.contains("<button class=\"inc\">1</button>") and h.lawful()
}
