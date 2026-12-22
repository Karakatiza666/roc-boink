app [Model, main] {
	core: "../../../../packages/core/main.roc",
	dvui: "../../../../packages/dvui/main.roc",
	pf: platform "../../../../platforms/dvui/main.roc",
}

import core.App
import core.View
import core.Ctx
import Top

# The DVUI app of tests/spec/specs/top.scm (LD3, `Ctx.top`).
Model : Top.Model

main = App.{ init!, view }

init! : Str, Ctx(Model) => Model
init! = |args, ctx| Top.init!(args, ctx)

view : View(Model)
view = Top.view
