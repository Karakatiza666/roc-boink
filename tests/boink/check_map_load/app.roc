app [Model, main] {
	pf: platform "../../../platforms/web/main.roc",
	core: "../../../packages/core/main.roc",
	html: "../../../packages/html/main.roc",
}

import core.App
import core.View
import core.Ctx
import Loads

# The app of the case check_map_load: Loads.boink has two type errors in its loads.
Model : Loads.Model

main = App.{ init!, view }

init! : Str, Ctx(Model) => Model
init! = |flags, ctx| Loads.init!(flags, ctx)

view : View(Model)
view = Loads.view
