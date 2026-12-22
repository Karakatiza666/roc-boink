app [Model, main] {
	core: "../../../../packages/core/main.roc",
	dvui: "../../../../packages/dvui/main.roc",
	pf: platform "../../../../platforms/dvui/main.roc",
}

import core.App
import core.View
import core.Ctx
import DoQuiet

# The DVUI app of tests/spec/specs/effect_do_quiet.scm (EF3b): the reply of a `do` is quiet.
Model : DoQuiet.Model

main = App.{ init!, view }

init! : Str, Ctx(Model) => Model
init! = |args, ctx| DoQuiet.init!(args, ctx)

view : View(Model)
view = DoQuiet.view
