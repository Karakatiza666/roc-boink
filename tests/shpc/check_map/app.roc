app [Model, init!, view] {
	pf: platform "../../../platforms/shpadoinkle/main.roc",
	core: "../../../packages/core/main.roc",
	html: "../../../packages/html/main.roc",
}

import core.View
import core.Ctx
import Jobs
import "note.txt" as note : Str

# shpc check maps roc's report on the staged copy back (docs/SHPC_DESIGN.md 5.9):
# a hole of the template (Jobs.shp), code shpc wrote for `bind:checked`, and this
# file, which also reads note.txt through its import path.
Model : Jobs.Model

init! : Str, Ctx(Model) => Model
init! = |flags, ctx| Jobs.init!(flags, ctx, note)

view : View(Model)
view = Jobs.view
