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

# Compile check of the goldens with no Roc warning (JF7 C8: static content for a slot that the
# child renders in an each), and an expect on the test host.
Model : Page.Model

main = App.{ init!, view }

init! : Str, Ctx(Model) => Model
init! = |_flags, _ctx| start

view : View(Model)
view = Page.view

start : Model
start = { w: { c: { xs: [{ id: 1, name: "a" }, { id: 2, name: "b" }] } } }

expect {
	h = TestHost.start(view, start)
	h.html().contains("<ul><li><b>x</b></li><li><b>x</b></li></ul>") and h.lawful()
}
