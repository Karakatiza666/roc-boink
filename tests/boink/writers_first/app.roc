app [Model, main] {
	pf: platform "../../../platforms/web/main.roc",
	core: "../../../packages/core/main.roc",
	html: "../../../packages/html/main.roc",
}

import core.App
import core.View
import core.Ctx
import Save

# Compile check of the golden Save.roc (F4): `ctx.at(...).first!(key, t)` lowers to
# `ctx.first!(key, boink_at_N(t))`, whose wrapper type-checks against the task's writers.
# The start mode itself runs in tests/dvui/sched/rules.scm and examples/structured_l3.
Model : Save.Model

main = App.{ init!, view }

init! : Str, Ctx(Model) => Model
init! = |flags, ctx| Save.init!(flags, ctx)

view : View(Model)
view = Save.view
