app [Model, main] {
	pf: platform "../../../platforms/web/main.roc",
	core: "../../../packages/core/main.roc",
	html: "../../../packages/html/main.roc",
}

import core.App
import core.View
import core.Ctx
import core.Template
import Shadow

# roc check of the golden Shadow.roc (docs/SCRIPT_MODULE_DESIGN.md 4.4, PU0): template code
# reads the items of `<script public>` as `Shadow.name` in place, also where Roc binds the name.
Model : Shadow.Model

main = App.{ init!, view, ops }

init! : Str, Ctx(Model) => Model
init! = |flags, ctx| Shadow.init!(flags, ctx)

view : View(Model)
view = Shadow.view

ops : (Template.Block -> Ctx(Model)), (Template.Block, View(Model) => {}) -> Template(Model)
ops = Shadow.ops
