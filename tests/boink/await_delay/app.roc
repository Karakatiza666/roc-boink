app [Model, main] {
	pf: platform "../../../platforms/web/main.roc",
	core: "../../../packages/core/main.roc",
	html: "../../../packages/html/main.roc",
}

import core.App
import core.View
import core.Ctx
import core.TestHost
import Loads

# Compile check of the golden Loads.roc (RT14): `delay={ms}` with a literal and with a
# model field. The key hole gives the delay and the key (`View.delay_key`); the test host
# reads the key alone.
Model : Loads.Model

main = App.{ init!, view }

init! : Str, Ctx(Model) => Model
init! = |flags, ctx| Loads.init!(flags, ctx)

view : View(Model)
view = Loads.view

expect {
	h = TestHost.start(view, { q: "a", wait_ms: 200, n: 0 })
	h.awaits() == ["\"a\"", "a/0"] and h.lawful()
}
