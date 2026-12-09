app [Model, init!, view, ops] {
	pf: platform "../../../platforms/web/main.roc",
	core: "../../../packages/core/main.roc",
	html: "../../../packages/html/main.roc",
}

import core.View
import core.Ctx
import core.Template
import Derived

# roc check of the golden Derived.roc (docs/TEMPLATES_DESIGN.md 5.5, DS4): template code
# reads the items of `<script module>`.
Model : Derived.Model

init! : Str, Ctx(Model) => Model
init! = |flags, ctx| Derived.init!(flags, ctx)

view : View(Model)
view = Derived.view

ops : (U32 -> Ctx(Model)), (U32, View(Model) => {}) -> Template(Model)
ops = Derived.ops
