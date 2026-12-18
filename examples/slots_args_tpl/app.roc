app [Model, main] {
	core: "../../packages/core/main.roc",
	html: "../../packages/html/main.roc",
	pf: platform "../../platforms/web/main.roc",
}

import core.App
import core.View
import core.Ctx
import core.Template
import Page

# Slot arguments (JF7 C4): the content of a row reads its argument and runs an each over
# a list in it; a slot at two each depths; a forward in an each. A write calls only the
# holes that read it. Run with tests/e2e/slots_args_tpl_test.roc.
Model : Page.Model

main = App.{ init!, view, ops }

init! : Str, Ctx(Model) => Model
init! = |flags, ctx| Page.init!(flags, ctx)

view : View(Model)
view = Page.view

# The op list for the ops platform flavors (scripts/roc-build-app.sh).
ops : (Template.Block -> Ctx(Model)), (Template.Block, View(Model) => {}) -> Template(Model)
ops = Page.ops
