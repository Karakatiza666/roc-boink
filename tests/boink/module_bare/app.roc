app [Model, init!, view, ops] {
	pf: platform "../../../platforms/web/main.roc",
	core: "../../../packages/core/main.roc",
	html: "../../../packages/html/main.roc",
}

import core.View
import core.Ctx
import core.Template
import Bare

# roc check of the golden Bare.roc (docs/TEMPLATES_DESIGN.md 5.5, DS4): template code
# reads the items of `<script module>`.
Model : Bare.Model

init! : Str, Ctx(Model) => Model
init! = |flags, ctx| Bare.init!(flags, ctx)

view : View(Model)
view = Bare.view

ops : (U32 -> Ctx(Model)), (U32, View(Model) => {}) -> Template(Model)
ops = Bare.ops
