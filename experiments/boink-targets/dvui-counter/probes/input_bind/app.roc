app [Model, main] {
	pf: platform "../../../../../platforms/dvui/main.roc",
	core: "../../../../../packages/core/main.roc",
}

import core.App
import core.View
import core.Ctx
import InputBind

# T1 probe: InputBind.boink on the DVUI platform, with no boink change.
Model : InputBind.Model

main = App.{ init!, view }

init! : Str, Ctx(Model) => Model
init! = |_args, _ctx| { name: "" }

view : View(Model)
view = InputBind.view
