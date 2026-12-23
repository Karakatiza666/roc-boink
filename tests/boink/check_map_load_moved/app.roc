app [Model, main] {
	pf: platform "../../../platforms/web/main.roc",
	core: "../../../packages/core/main.roc",
	html: "../../../packages/html/main.roc",
}

import core.App
import core.View
import core.Ctx
import Moved

# The app of the case check_map_load_moved: Moved.boink has a type error after `user(m)` in each of
# two definitions that move into the module.
Model : Moved.Model

main = App.{ init!, view }

init! : Str, Ctx(Model) => Model
init! = |flags, ctx| Moved.init!(flags, ctx)

view : View(Model)
view = Moved.view
