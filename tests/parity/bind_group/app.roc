app [Model, main] {
	core: "../../../packages/core/main.roc",
	html: "../../../packages/html/main.roc",
	pf: platform "../../../platforms/web/main.roc",
}

import core.App
import core.View
import core.Ctx
import core.Template
import BindGroup

# JF1: `bind:group` on radios and checkboxes (tests/parity/specs/bind_group_types.scm, web and Blitz).
Model : BindGroup.Model

main = App.{ init!, view, ops }

init! : Str, Ctx(Model) => Model
init! = |flags, ctx| BindGroup.init!(flags, ctx)

view : View(Model)
view = BindGroup.view

ops : (Template.Block -> Ctx(Model)), (Template.Block, View(Model) => {}) -> Template(Model)
ops = BindGroup.ops
