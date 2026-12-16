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

# A template from a plugin (PL1): Page.up is not a `.boink` file. The Roc plugin of
# Build.roc (plugins/upper) claims `.up` files and gives boink their template text, which
# boink compiles to the module `Page`. tests/plugin/run.sh builds this app with `boink build`.
Model : Page.Model

main = App.{ init!, view, ops }

init! : Str, Ctx(Model) => Model
init! = |flags, ctx| Page.init!(flags, ctx)

view : View(Model)
view = Page.view

ops : (Template.Block -> Ctx(Model)), (Template.Block, View(Model) => {}) -> Template(Model)
ops = Page.ops
