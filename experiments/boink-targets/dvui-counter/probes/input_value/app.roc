app [Model, main] {
	pf: platform "../../../../../platforms/dvui/main.roc",
	core: "../../../../../packages/core/main.roc",
}

import core.App
import core.View
import core.Ctx
import InputValue

# T1 probe: InputValue.boink on the DVUI platform, with no boink change.
Model : InputValue.Model

main = App.{ init!, view }

init! : Str, Ctx(Model) => Model
init! = |_args, _ctx| { name: "" }

view : View(Model)
view = InputValue.view
