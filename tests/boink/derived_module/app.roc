app [Model, main] {
	pf: platform "../../../platforms/web/main.roc",
	core: "../../../packages/core/main.roc",
	html: "../../../packages/html/main.roc",
}

import core.App
import core.View
import core.Ctx
import core.Template
import Derived

# roc check of the golden Derived.roc (docs/TEMPLATES_DESIGN.md 5.5, DS4): template code
# reads the items of `<script module>`.
Model : Derived.Model

main = App.{ init!, view, ops }

init! : Str, Ctx(Model) => Model
init! = |flags, ctx| Derived.init!(flags, ctx)

view : View(Model)
view = Derived.view

ops : (Template.Block -> Ctx(Model)), (Template.Block, View(Model) => {}) -> Template(Model)
ops = Derived.ops
