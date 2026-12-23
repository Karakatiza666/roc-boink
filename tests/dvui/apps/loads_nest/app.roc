app [Model, main] {
	core: "../../../../packages/core/main.roc",
	dvui: "../../../../packages/dvui/main.roc",
	pf: platform "../../../../platforms/dvui/main.roc",
}

import core.App
import core.View
import core.Ctx
import Nest

# The DVUI app of tests/spec/specs/loads_nest.scm (LD5): the script of tests/spec/loads_nest in DVUI
# elements, with an `Api` whose URLs count the runs of each request.
Model : Nest.Model

main = App.{ init!, view }

init! : Str, Ctx(Model) => Model
init! = |args, ctx| Nest.init!(args, ctx)

view : View(Model)
view = Nest.view
