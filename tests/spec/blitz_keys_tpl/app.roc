app [Model, main] {
	pf: platform "../../../platforms/web/main.roc",
	core: "../../../packages/core/main.roc",
	html: "../../../packages/html/main.roc",
}

import core.App
import core.View
import core.Ctx
import core.Template
import BlitzKeys

# The template app of tests/spec/specs/blitz_keys.scm, on the Blitz driver.
Model : BlitzKeys.Model

main = App.{ init!, view, ops }

init! : Str, Ctx(Model) => Model
init! = |flags, ctx| BlitzKeys.init!(flags, ctx)

view : View(Model)
view = BlitzKeys.view

ops : (Template.Block -> Ctx(Model)), (Template.Block, View(Model) => {}) -> Template(Model)
ops = BlitzKeys.ops
