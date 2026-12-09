app [Model, init!, view] {
	pf: platform "../../../platforms/dvui/main.roc",
	core: "../../../packages/core/main.roc",
	dvui: "../../../packages/dvui/main.roc",
}

import core.View
import core.Ctx
import Picked

# PG1: Picked.roc is boink's module of Picked.boink for the DVUI target (run.sh): the `picked`
# event of a button becomes an `On("picked", ...)` hole in its view.
Model : Picked.Model

init! : Str, Ctx(Model) => Model
init! = |_args, _ctx| { names: [], refused: 0 }

view : View(Model)
view = Picked.view
