app [Model, main] {
	core: "../../packages/core/main.roc",
	html: "../../packages/html/main.roc",
	pf: platform "../../platforms/web/main.roc",
}

import core.App
import core.Ctx
import core.Template
import core.View
import Routes

# Loads and the typed cache `Loaded`, in a routed app (docs/GUIDE.md "Loads and the cache").
# The root layout owns the caches, the pages declare the loads. The dev server gives the files
# of www/ and refuses the PUT of a rename, so a new name goes back.
Model : Routes.Model

main = App.{ init!, view, ops }

init! : Str, Ctx(Model) => Model
init! = |flags, ctx| Routes.init!(flags, ctx)

view : View(Model)
view = Routes.view

ops : (Template.Block -> Ctx(Model)), (Template.Block, View(Model) => {}) -> Template(Model)
ops = Routes.ops
