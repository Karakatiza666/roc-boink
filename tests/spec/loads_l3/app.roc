app [Model, main] {
	core: "../../../packages/core/main.roc",
	pf: platform "../../../platforms/web/main.roc",
}

import core.App
import core.Ctx
import core.View
import Loads

# Loads.roc on the web platform (tests/spec/specs/loads.scm); on Blitz through the spec host.
Model : Loads.Model

main = App.{ init!, view }

init! : Str, Ctx(Model) => Model
init! = |_flags, _ctx| Loads.init({})

view : View(Model)
view = Loads.view({ root: |kids| View.el("main", [], kids), stack: "div", line: "p" })
