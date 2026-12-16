app [Model, main] {
	pf: platform "../../../platforms/web/main.roc",
	core: "../../../packages/core/main.roc",
	html: "../../../packages/html/main.roc",
}

import core.App
import core.View
import core.Ctx
import core.Template
import Parent

# roc check of the goldens Parent.roc and Card.roc (docs/TEMPLATES_DESIGN.md 5.5, DS1): read sets
# through the functions of `<script>` in a component and in a component prop.
Model : Parent.Model

main = App.{ init!, view, ops }

init! : Str, Ctx(Model) => Model
init! = |flags, ctx| Parent.init!(flags, ctx)

view : View(Model)
view = Parent.view

ops : (Template.Block -> Ctx(Model)), (Template.Block, View(Model) => {}) -> Template(Model)
ops = Parent.ops
