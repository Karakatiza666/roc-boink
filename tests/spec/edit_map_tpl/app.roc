app [Model, main] {
	pf: platform "../../../platforms/web/main.roc",
	core: "../../../packages/core/main.roc",
	html: "../../../packages/html/main.roc",
}

import core.App
import core.View
import core.Ctx
import core.Template
import EditMap

# The template app of tests/spec/specs/edit_map.scm (row PF4): reporting maps and filters
# (docs/TEMPLATES_DESIGN.md 4.5) on the web runner and the Blitz driver.
Model : EditMap.Model

main = App.{ init!, view, ops }

init! : Str, Ctx(Model) => Model
init! = |flags, ctx| EditMap.init!(flags, ctx)

view : View(Model)
view = EditMap.view

ops : (Template.Block -> Ctx(Model)), (Template.Block, View(Model) => {}) -> Template(Model)
ops = EditMap.ops
