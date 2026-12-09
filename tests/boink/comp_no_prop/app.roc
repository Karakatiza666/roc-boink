app [Model, main] {
	pf: platform "../../../platforms/web/main.roc",
	core: "../../../packages/core/main.roc",
	html: "../../../packages/html/main.roc",
}

import core.App
import core.View
import core.Ctx
import core.TestHost
import Parent

# Compile check of the goldens Parent.roc, Middle.roc and Inner.roc (BG4: no unused `props`
# in `boink_comp` of a component whose nested use passes none of its props), and expects on
# the test host (scripts/boink-test.sh runs `roc check` and `roc test`).
Model : Parent.Model

main = App.{ init!, view }

init! : Str, Ctx(Model) => Model
init! = |flags, ctx| Parent.init!(flags, ctx)

view : View(Model)
view = Parent.view

start : Model
start = { mid: { a: { n: 1 } }, title: "T" }

# The middle shows its prop, the inner use its state.
expect {
	h = TestHost.start(view, start)
	t = h.html()
	t.contains("<h2>T</h2>") and t.contains("n 1") and h.lawful()
}

# A write of the parent's field reaches the middle's prop.
expect {
	h = TestHost.start(view, start).fire_on("button.title", 0, "click", "")
	t = h.html()
	t.contains("<h2>T!</h2>") and t.contains("n 1") and h.lawful()
}
