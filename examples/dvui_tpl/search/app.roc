app [Model, init!, view] {
	pf: platform "../../../platforms/dvui/main.roc",
	core: "../../../packages/core/main.roc",
	dvui: "../../../packages/dvui/main.roc",
}

import core.View
import core.Ctx
import Search

# A search with `{#await}` as a .boink template on the DVUI platform (docs/dvui/TEMPLATES.md,
# step AW6.1b). The DVUI host starts each await's task, cancels it on a new key and
# settles its part; search.txt checks the hole calls of each step and the render law.
Model : Search.Model

init! : Str, Ctx(Model) => Model
init! = |args, ctx| Search.init!(args, ctx)

view : View(Model)
view = Search.view
