app [Model, main] {
	pf: platform "{{roc-boink-web}}",
	core: "{{roc-boink-core}}",
	html: "{{roc-boink-html}}",
}

import core.App
import core.View
import core.Ctx
import core.Template
import Routes

# The browser half. server.roc renders the same views on the server, and the page takes over
# the nodes that the server sent. The router is the one that boink makes from routes/: a page
# is a Page.boink, a layout a Layout.boink, and the folders are the URLs.
Model : Routes.Model

main = App.{ init!, view, ops }

init! : Str, Ctx(Model) => Model
init! = |flags, ctx| Routes.init!(flags, ctx)

view : View(Model)
view = Routes.view

ops : (Template.Block -> Ctx(Model)), (Template.Block, View(Model) => {}) -> Template(Model)
ops = Routes.ops
