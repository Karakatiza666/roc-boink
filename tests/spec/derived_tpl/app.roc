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

# The template app of tests/spec/specs/derived.scm (docs/TEMPLATES_DESIGN.md 5.5, DS1): read sets
# through the functions of `<script>`.
Model : Derived.Model

main = App.{ init!, view, ops }

init! : Str, Ctx(Model) => Model
init! = |flags, ctx| Derived.init!(flags, ctx)

view : View(Model)
view = Derived.view

ops : (Template.Block -> Ctx(Model)), (Template.Block, View(Model) => {}) -> Template(Model)
ops = Derived.ops
