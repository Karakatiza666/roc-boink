app [Model, init!, ops, view] {
	core: "../../../packages/core/main.roc",
	html: "../../../packages/html/main.roc",
	pf: platform "../../../platforms/desktop/main.roc",
}

import core.View
import core.Ctx
import core.Template
import TodoMvc

# TodoMVC from a template on the desktop: TodoMvc.shp (a copy of
# examples/todomvc_shp/TodoMvc.shp), compiled by shpc (zig/shpc/) next to it.
# `scripts/desktop.sh run examples/desktop/todomvc_shp/app.roc` builds it with shpc
# and the `ops` flavor of the platform, which takes `ops` (the op list with the read
# and write sets of the template) in place of `Template.lower(view)`; the plain
# platform takes `view` and ignores `ops` (docs/gpu/blitz-design.md 12, "Sets and
# dev mode").
Model : TodoMvc.Model

init! : Str, Ctx(Model) => Model
init! = |flags, ctx| TodoMvc.init!(flags, ctx)

view : View(Model)
view = TodoMvc.view

# The op list for the `ops` flavor (scripts/desktop.sh).
ops : (U32 -> Ctx(Model)) -> Template(Model)
ops = TodoMvc.ops
