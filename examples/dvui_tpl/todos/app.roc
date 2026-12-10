app [Model, main] {
	pf: platform "../../../platforms/dvui/main.roc",
	core: "../../../packages/core/main.roc",
	dvui: "../../../packages/dvui/main.roc",
}

import core.App
import core.View
import core.Ctx
import Todos

# The todo list as a .boink template on the DVUI platform (docs/dvui/TEMPLATES.md).
# `boink build` compiles Todos.boink to Todos.roc in a staged copy (.boink/), then
# builds the app; the platform lowers `view` as for a Dvui.roc app.
Model : Todos.Model

main = App.{ init!, view }

init! : Str, Ctx(Model) => Model
init! = |args, ctx| Todos.init!(args, ctx)

view : View(Model)
view = Todos.view
