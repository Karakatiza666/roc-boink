app [Model, main] {
	core: "../../../packages/core/main.roc",
	dvui: "../../../packages/dvui/main.roc",
	pf: platform "../../../platforms/dvui/main.roc",
}

import core.App
import core.Ctx
import core.View
import Loads

# Loads.roc on the DVUI platform (tests/spec/specs/loads.scm).
Model : Loads.Model

main = App.{ init!, view }

init! : Str, Ctx(Model) => Model
init! = |_args, _ctx| Loads.init({})

view : View(Model)
view = Loads.view({ root: |kids| View.node("window", [], [View.node("column", [], kids)]), stack: "column", line: "label" })
