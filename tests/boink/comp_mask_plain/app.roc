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

# Compile check of the goldens (JF7 C8: an app with no handler whose component masks the scope
# of a use; the `modes` literal of the app's scope has its type, `7.U8`), and an expect on the
# test host.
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
	h.html().contains("<li>1</li><li>2</li></ul><b>a</b><b>b</b>") and h.lawful()
}
