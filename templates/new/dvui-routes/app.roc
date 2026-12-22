app [Model, main] {
	pf: platform "{{roc-boink-dvui-platform}}",
	core: "{{roc-boink-core}}",
	dvui: "{{roc-boink-dvui}}",
}

import core.App
import core.View
import core.Ctx
import core.Template
import Routes

# The router that boink makes from routes/: a page is a Page.boink, a layout a Layout.boink,
# and the folders are the URLs. `Routes.init!`, `Routes.view` and `Routes.ops` are the app.
Model : Routes.Model

main = App.{ init!, view, ops }

init! : Str, Ctx(Model) => Model
init! = |flags, ctx| Routes.init!(flags, ctx)

view : View(Model)
view = Routes.view

ops : (Template.Block -> Ctx(Model)), (Template.Block, View(Model) => {}) -> Template(Model)
ops = Routes.ops
