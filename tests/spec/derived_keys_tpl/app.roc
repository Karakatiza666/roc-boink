app [Model, main] {
	pf: platform "../../../platforms/web/main.roc",
	core: "../../../packages/core/main.roc",
	html: "../../../packages/html/main.roc",
}

import core.App
import core.View
import core.Ctx
import core.Template
import Keys

# The template app of tests/spec/specs/derived_keys.scm (docs/TEMPLATES_DESIGN.md 5.5,
# DS1): a script function in the filter of an each.
Model : Keys.Model

main = App.{ init!, view, ops }

init! : Str, Ctx(Model) => Model
init! = |flags, ctx| Keys.init!(flags, ctx)

view : View(Model)
view = Keys.view

ops : (Template.Block -> Ctx(Model)), (Template.Block, View(Model) => {}) -> Template(Model)
ops = Keys.ops
