app [Model, main] {
	pf: platform "../../../../platforms/web/main.roc",
	core: "../../../../packages/core/main.roc",
	html: "../../../../packages/html/main.roc",
}

import core.App
import core.View
import core.Ctx
import core.Template
import Main

# An app with no routes: one page, and its flags are empty, as in the browser.
Model : Main.Model

main = App.{ init!, view, ops }

init! : Str, Ctx(Model) => Model
init! = |flags, ctx| Main.init!(flags, ctx)

view : View(Model)
view = Main.view

ops : (Template.Block -> Ctx(Model)), (Template.Block, View(Model) => {}) -> Template(Model)
ops = Main.ops
