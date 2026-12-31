app [Model, main] {
	core: "../../packages/core/main.roc",
	html: "../../packages/html/main.roc",
	pf: platform "../../platforms/web/main.roc",
}

import core.App
import core.View
import core.Ctx
import core.Template
import Shop

# Imports by path (docs/GUIDE.md "Imports by path"): the template Shop takes its components and
# a Roc module from subdirectories of lib/. Run with tests/e2e/lib_test.roc (scripts/boink-e2e.sh).
Model : Shop.Model

main = App.{ init!, view, ops }

init! : Str, Ctx(Model) => Model
init! = |args, ctx| Shop.init!(args, ctx)

view : View(Model)
view = Shop.view

ops : (Template.Block -> Ctx(Model)), (Template.Block, View(Model) => {}) -> Template(Model)
ops = Shop.ops
