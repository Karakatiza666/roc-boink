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

# Compile check of the goldens Spaced.roc and Newline.roc: the block tag of an await ends
# at its `}`, so each await is the one root and the pending part has one element.
Model : Spaced.Model

main = App.{ init!, view }

init! : Str, Ctx(Model) => Model
init! = |flags, ctx| Spaced.init!(flags, ctx)

view : View(Model)
view = Spaced.view

newline_view : View(Model)
newline_view = Newline.view

expect {
	h = TestHost.start(view, { q: "a" })
	g = TestHost.start(newline_view, { q: "a" })
	h.awaits() == g.awaits() and h.awaits().len() == 1 and h.lawful() and g.lawful()
}
