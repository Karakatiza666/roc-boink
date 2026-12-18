app [Model, main] {
	core: "../../packages/core/main.roc",
	html: "../../packages/html/main.roc",
	pf: platform "../../platforms/web/main.roc",
}

import core.App
import core.View
import core.Ctx
import core.Template
import TodoMvc

# TodoMVC from a template: TodoMvc.boink, compiled by boink (zig/boink/) to
# TodoMvc.roc next to it (docs/TEMPLATES_DESIGN.md). scripts/roc-build-app.sh runs
# boink first. The app root stays plain Roc: boink makes a module, not an app.
Model : TodoMvc.Model

main = App.{ init!, view, ops }

init! : Str, Ctx(Model) => Model
init! = |flags, ctx| TodoMvc.init!(flags, ctx)

view : View(Model)
view = TodoMvc.view

# The op list (`main` gives it; the platform runs it in place of lowering `view`).
ops : (Template.Block -> Ctx(Model)), (Template.Block, View(Model) => {}) -> Template(Model)
ops = TodoMvc.ops

# Parts adapted from Joy (niclas-ahden/joy, Apache-2.0; licenses/joy/), changed.
