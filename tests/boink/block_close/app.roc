app [Model, main] {
	pf: platform "../../../platforms/web/main.roc",
	core: "../../../packages/core/main.roc",
	html: "../../../packages/html/main.roc",
}

import core.App
import core.View
import core.Ctx
import core.TestHost
import Spaced
import Newline

# Compile check of the goldens: every block tag ends at its `}`.
Model : Spaced.Model

main = App.{ init!, view }

init! : Str, Ctx(Model) => Model
init! = |flags, ctx| Spaced.init!(flags, ctx)

view : View(Model)
view = Spaced.view

newline_view : View(Model)
newline_view = Newline.view

expect {
	m = { q: "a", n: 1, rows: ["x"], st: Open("o"), text: "t" }
	h = TestHost.start(view, m)
	g = TestHost.start(newline_view, m)
	h.lawful() and g.lawful()
}
