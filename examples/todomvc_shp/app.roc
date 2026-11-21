app [Model, init!, view] {
	pf: platform "../../platforms/shpadoinkle/main.roc",
	core: "../../packages/core/main.roc",
	html: "../../packages/html/main.roc",
}

import core.View
import core.Ctx
import TodoMvc

# TodoMVC from a template: TodoMvc.shp, compiled by shpc (zig/shpc/) to
# TodoMvc.roc next to it (docs/SHPC_DESIGN.md). scripts/roc-build-app.sh runs
# shpc first. The app root stays plain Roc: shpc makes a module, not an app.
Model : TodoMvc.Model

init! : Str, Ctx(Model) => Model
init! = |flags, ctx| TodoMvc.init!(flags, ctx)

view : View(Model)
view = TodoMvc.view
