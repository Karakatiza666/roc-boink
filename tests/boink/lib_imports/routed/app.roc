app [Model, main] {
	core: "../../../../packages/core/main.roc",
	html: "../../../../packages/html/main.roc",
	pf: platform "../../../../platforms/web/main.roc",
}

import core.App
import core.Ctx
import core.TestHost
import core.View
import Routes

Model : Routes.Model

main = App.{ init!, view }

init! : Str, Ctx(Model) => Model
init! = |flags, ctx| Routes.init!(flags, ctx)

view : View(Model)
view = Routes.view

html_at : Str -> Str
html_at = |url| TestHost.start(view, Routes.start("${url}\n0\n")).html()

# The Badge beside app.roc, and the one of lib/ui/ under another name.
expect html_at("/").contains("<p><i>home</i><b>[home]</b></p>")
expect html_at("/posts/3").contains("<h1><b>[post 3]</b></h1>")
