app [Model, main] {
	core: "../../../../packages/core/main.roc",
	dvui: "../../../../packages/dvui/main.roc",
	pf: platform "../../../../platforms/dvui/main.roc",
}

import core.App
import core.View
import core.Ctx
import Wake

# The DVUI app of tests/spec/specs/when_wake.scm (WK1).
Model : Wake.Model

main = App.{ init!, view }

init! : Str, Ctx(Model) => Model
init! = |args, ctx| Wake.init!(args, ctx)

view : View(Model)
view = Wake.view
