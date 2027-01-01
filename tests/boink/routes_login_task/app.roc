app [Model, main] {
	pf: platform "../../../platforms/web/main.roc",
	core: "../../../packages/core/main.roc",
	html: "../../../packages/html/main.roc",
}

import core.App
import core.View
import core.Ctx
import Routes

# A compile check: the handlers of routes/ start tasks that read fields of the page.
Model : Routes.Model

main = App.{ init!, view }

init! : Str, Ctx(Model) => Model
init! = |flags, _ctx| Routes.start(flags)

view : View(Model)
view = Routes.view
