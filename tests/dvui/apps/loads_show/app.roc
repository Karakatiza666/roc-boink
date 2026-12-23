app [Model, main] {
	core: "../../../../packages/core/main.roc",
	dvui: "../../../../packages/dvui/main.roc",
	pf: platform "../../../../platforms/dvui/main.roc",
}

import core.App
import core.View
import core.Ctx
import Show

# The DVUI app of tests/spec/specs/loads_show.scm (LD5, a load in a `show` part).
Model : Show.Model

main = App.{ init!, view }

init! : Str, Ctx(Model) => Model
init! = |args, ctx| Show.init!(args, ctx)

view : View(Model)
view = Show.view
