app [Model, main] {
	pf: platform "../../../platforms/web/main.roc",
	core: "../../../packages/core/main.roc",
	html: "../../../packages/html/main.roc",
}

import core.App
import core.View
import core.Ctx
import Notify

# The `ctx` of `do` is a `Cmd` (docs/EFFECT_DESIGN.md 4, 6): it has no task functions, so a
# script function that gets it and starts a task fails at `roc check` (EF3b).
Model : Notify.Model

main = App.{ init!, view }

init! : Str, Ctx(Model) => Model
init! = |flags, ctx| Notify.init!(flags, ctx)

view : View(Model)
view = Notify.view
