app [Model, init!, view, ops] {
	pf: platform "../../../platforms/web/main.roc",
	core: "../../../packages/core/main.roc",
	html: "../../../packages/html/main.roc",
}

import core.View
import core.Ctx
import core.Template
import Derived

# The template app of tests/spec/specs/derived.scm (docs/TEMPLATES_DESIGN.md 5.5, DS1): read sets
# through the functions of `<script>`.
Model : Derived.Model

init! : Str, Ctx(Model) => Model
init! = |flags, ctx| Derived.init!(flags, ctx)

view : View(Model)
view = Derived.view

ops : (U32 -> Ctx(Model)), (U32, View(Model) => {}) -> Template(Model)
ops = Derived.ops
