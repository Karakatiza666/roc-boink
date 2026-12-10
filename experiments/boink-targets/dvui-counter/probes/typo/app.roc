app [Model, main] {
	pf: platform "../../../../../platforms/dvui/main.roc",
	core: "../../../../../packages/core/main.roc",
}

import core.App
import core.View
import core.Ctx
import Typo

# T1 probe: Typo.boink on the DVUI platform, with no boink change.
Model : Typo.Model

main = App.{ init!, view }

init! : Str, Ctx(Model) => Model
init! = |_args, _ctx| { count: 0 }

view : View(Model)
view = Typo.view
