app [Model, init!, view, ops] {
	pf: platform "../../../platforms/web/main.roc",
	core: "../../../packages/core/main.roc",
	html: "../../../packages/html/main.roc",
}

import core.View
import core.Ctx
import core.Template
import GenNames

# The template app of tests/spec/specs/gen_names.scm (GN1): the
# names of the generated code start with `boink_`.
Model : GenNames.Model

init! : Str, Ctx(Model) => Model
init! = |flags, ctx| GenNames.init!(flags, ctx)

view : View(Model)
view = GenNames.view

ops : (U32 -> Ctx(Model)), (U32, View(Model) => {}) -> Template(Model)
ops = GenNames.ops
