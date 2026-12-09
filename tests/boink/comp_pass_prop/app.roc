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

# Compile check of the goldens Parent.roc, Middle.roc and Inner.roc (BG2: no unused `scope` or
# `props` in a component that passes a prop on), and expects on the test host
# (scripts/boink-test.sh runs `roc check` and `roc test`).
Model : Parent.Model

main = App.{ init!, view }

init! : Str, Ctx(Model) => Model
init! = |flags, ctx| Parent.init!(flags, ctx)

view : View(Model)
view = Parent.view

start : Model
start = { mid: { a: { n: 1 }, b: { n: 2 }, c: { n: 3 }, name: "own" }, title: "T" }

# Each inner use shows its prop: the parent's prop passed on, the middle's state, a constant.
expect {
	h = TestHost.start(view, start)
	t = h.html()
	t.contains("T 1") and t.contains("own 2") and t.contains("const 3") and h.lawful()
}

# A write of the parent's field reaches the inner use through the prop passed on.
expect {
	h = TestHost.start(view, start).fire_on("button.title", 0, "click", "")
	t = h.html()
	t.contains("T! 1") and t.contains("own 2") and h.lawful()
}
