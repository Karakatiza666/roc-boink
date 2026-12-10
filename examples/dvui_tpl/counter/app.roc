app [Model, main] {
	pf: platform "../../../platforms/dvui/main.roc",
	core: "../../../packages/core/main.roc",
	dvui: "../../../packages/dvui/main.roc",
}

import core.App
import core.View
import core.Ctx
import Counter

# The counter as a .boink template on the DVUI platform (docs/dvui/TEMPLATES.md).
# `boink build` compiles Counter.boink to Counter.roc in a staged copy (.boink/), then
# builds the app; the platform lowers `view` as for a Dvui.roc app.
Model : Counter.Model

main = App.{ init!, view }

init! : Str, Ctx(Model) => Model
init! = |args, ctx| Counter.init!(args, ctx)

view : View(Model)
view = Counter.view
