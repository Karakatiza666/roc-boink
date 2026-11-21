app [Model, init!, view] {
	pf: platform "../../../platforms/shpadoinkle/main.roc",
	core: "../../../packages/core/main.roc",
	html: "../../../packages/html/main.roc",
}

import core.View
import core.Ctx
import Features

# Compile check of the golden Features.roc (scripts/shpc-test.sh).
Model : Features.Model

init! : Str, Ctx(Model) => Model
init! = |flags, ctx| Features.init!(flags, ctx)

view : View(Model)
view = Features.view
