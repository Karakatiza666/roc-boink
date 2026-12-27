app [Model, main] {
	core: "../../../packages/core/main.roc",
	pf: platform "../../../platforms/web/main.roc",
}

import core.App
import core.Ctx
import core.View
import Steady

# tests/spec/specs/service_steady.scm on the web (Steady.roc).
Model : Steady.Model

main = App.{ init!, view, services: Steady.entries }

init! : Str, Ctx(Model) => Model
init! = |_flags, _ctx| Steady.init({})

view : View(Model)
view = Steady.view_of("main", "p")
