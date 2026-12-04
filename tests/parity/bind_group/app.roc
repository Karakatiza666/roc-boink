app [Model, init!, ops, view] {
	core: "../../../packages/core/main.roc",
	html: "../../../packages/html/main.roc",
	pf: platform "../../../platforms/web/main.roc",
}

import core.View
import core.Ctx
import core.Template
import BindGroup

# JF1: `bind:group` on radios and checkboxes (tests/parity/specs/bind_group_types.scm, web and Blitz).
Model : BindGroup.Model

init! : Str, Ctx(Model) => Model
init! = |flags, ctx| BindGroup.init!(flags, ctx)

view : View(Model)
view = BindGroup.view

ops : (U32 -> Ctx(Model)), (U32, View(Model) => {}) -> Template(Model)
ops = BindGroup.ops
