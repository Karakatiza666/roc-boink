app [Model, main] {
	core: "@CORE@",
	html: "@HTML@",
	pf: platform "@PLATFORM@",
	site: "../lib/main.roc",
}

import core.App
import core.Ctx
import core.Template exposing [Block]
import core.View
import site.Page

# The browser half: the model of the path that the server rendered (the flags).
Model : Page.Model

main = App.{ init!, view, ops }

init! : Str, Ctx(Model) => Model
init! = |flags, _ctx| Page.of_path(flags)

view : View(Model)
view = Page.view

ops : (Block -> Ctx(Model)), (Block, View(Model) => {}) -> Template(Model)
ops = Page.ops
