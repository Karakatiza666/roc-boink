app [Model, main] {
	pf: platform "../../../platforms/web/main.roc",
	core: "../../../packages/core/main.roc",
	html: "../../../packages/html/main.roc",
}

import core.App
import core.View
import core.Ctx
import core.Template
import core.TestHost
import Keyed

# `{@render e key={k}}` (docs/RENDER_VALUE_DESIGN.md 5.1, G6): the key is `k`, not the values
# `e` reads.
Model : Keyed.Model

main = App.{ init!, view, ops }

init! : Str, Ctx(Model) => Model
init! = |flags, ctx| Keyed.init!(flags, ctx)

view : View(Model)
view = Keyed.view

ops : (Template.Block -> Ctx(Model)), (Template.Block, View(Model) => {}) -> Template(Model)
ops = Keyed.ops

start : Model
start = { xs: ["a", "b"], other: 0 }

expect {
	h = TestHost.start(view, start)
	h.lawful() and h.html().contains("<b>2</b>")
}

# A change of a name `e` reads that keeps `k`: no view is built (no DOM write).
expect {
	h = TestHost.start(view, start).fire(0, "")
	h.lawful() and h.writes() == 0
}

# A change of `k`: a new view.
expect {
	h = TestHost.start(view, start).fire(1, "")
	h.lawful() and h.html().contains("<b>3</b>") and h.writes() > 0
}
