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

# Compile check of the goldens Page.roc and Card.roc (JF7: content in an app parent, a slot with
# a fallback, a slot at the root of a block, a slot among the kids of an element), and expects
# on the test host (scripts/boink-test.sh runs `roc check` and `roc test`).
Model : Page.Model

main = App.{ init!, view }

init! : Str, Ctx(Model) => Model
init! = |flags, ctx| Page.init!(flags, ctx)

view : View(Model)
view = Page.view

start : Model
start = { a: { open: Bool.True }, b: { open: Bool.True }, n: 0, name: "N" }

# The first use shows its content in each slot; the second the fallback of `header` only.
expect {
	h = TestHost.start(view, start)
	t = h.html()
	t.contains("<i class=\"h\">N</i>") and t.contains("<b>B</b>") and !t.contains("<b>A</b>") and t.contains("<li class=\"x1\">N</li><li class=\"x2\">x2</li><li class=\"last\">") and h.lawful()
}

# A handler in the content writes the parent's field.
expect {
	h = TestHost.start(view, start).fire_on("button.inc", 0, "click", "")
	t = h.html()
	t.contains("+</button> 1</div>") and h.lawful()
}

# A write of the parent's field reaches the content in two slots.
expect {
	h = TestHost.start(view, start).fire_on("button.name", 0, "click", "")
	t = h.html()
	t.contains("<i class=\"h\">N!</i>") and t.contains("<li class=\"x1\">N!</li>") and h.lawful()
}

# The component's own handler closes its `{#if}`: the content in it leaves.
expect {
	h = TestHost.start(view, start).fire_on("h2", 0, "click", "")
	t = h.html()
	!t.contains("class=\"kid\"") and t.contains("<i class=\"h\">N</i>") and h.lawful()
}
