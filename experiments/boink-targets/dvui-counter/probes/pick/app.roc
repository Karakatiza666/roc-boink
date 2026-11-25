app [Model, init!, view] {
	pf: platform "../../../../../platforms/dvui/main.roc",
	core: "../../../../../packages/core/main.roc",
}

import core.View
import core.Ctx
import Pick

# T1 probe: Pick.boink on the DVUI platform, with no boink change.
Model : Pick.Model

init! : Str, Ctx(Model) => Model
init! = |_args, _ctx| { pick: "apple" }

view : View(Model)
view = Pick.view
