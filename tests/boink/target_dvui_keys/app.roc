app [Model, main] {
	core: "../../../packages/core/main.roc",
	dvui: "../../../packages/dvui/main.roc",
	pf: platform "../../../platforms/dvui/main.roc",
}

import core.App
import core.View
import core.Ctx
import Keys

# Keys.roc is boink's module of Keys.boink for the DVUI target (run.sh).
Model : Keys.Model

main = App.{ init!, view }

init! : Str, Ctx(Model) => Model
init! = |args, ctx| Keys.init!(args, ctx)

view : View(Model)
view = Keys.view
