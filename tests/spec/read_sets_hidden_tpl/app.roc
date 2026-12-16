app [Model, main] {
	pf: platform "../../../platforms/web/main.roc",
	core: "../../../packages/core/main.roc",
	html: "../../../packages/html/main.roc",
}

import core.App
import core.View
import core.Ctx
import core.Template
import Hidden

# The template app of tests/spec/specs/read_sets_hidden.scm (docs/TEMPLATES_DESIGN.md 5.5,
# LX2): reads that the scan of free names does not see.
Model : Hidden.Model

main = App.{ init!, view, ops }

init! : Str, Ctx(Model) => Model
init! = |flags, ctx| Hidden.init!(flags, ctx)

view : View(Model)
view = Hidden.view

ops : (Template.Block -> Ctx(Model)), (Template.Block, View(Model) => {}) -> Template(Model)
ops = Hidden.ops
