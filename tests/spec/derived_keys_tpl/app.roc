app [Model, init!, view, ops] {
	pf: platform "../../../platforms/web/main.roc",
	core: "../../../packages/core/main.roc",
	html: "../../../packages/html/main.roc",
}

import core.View
import core.Ctx
import core.Template
import Keys

# The template app of tests/spec/specs/derived_keys.scm (docs/TEMPLATES_DESIGN.md 5.5,
# DS1): a script function in the filter of an each.
Model : Keys.Model

init! : Str, Ctx(Model) => Model
init! = |flags, ctx| Keys.init!(flags, ctx)

view : View(Model)
view = Keys.view

ops : (U32 -> Ctx(Model)), (U32, View(Model) => {}) -> Template(Model)
ops = Keys.ops
