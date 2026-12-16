app [Model, main] {
	pf: platform "../../../platforms/web/main.roc",
	core: "../../../packages/core/main.roc",
	html: "../../../packages/html/main.roc",
}

import core.App
import core.View
import core.Ctx
import core.Template exposing [Block]
import GenNames

# The template app of tests/spec/specs/gen_names.scm (GN1): the
# names of the generated code start with `boink_`.
Model : GenNames.Model

main = App.{ init!, view, ops }

init! : Str, Ctx(Model) => Model
init! = |flags, ctx| GenNames.init!(flags, ctx)

view : View(Model)
view = GenNames.view

ops : (Block -> Ctx(Model)), (Block, View(Model) => {}) -> Template(Model)
ops = GenNames.ops
