app [Model, main] {
	pf: platform "../../../platforms/dvui/main.roc",
	core: "../../../packages/core/main.roc",
	dvui: "../../../packages/dvui/main.roc",
}

import core.App
import core.View
import core.Ctx
import Rows

# A windowed list as a .boink template on the DVUI platform (docs/dvui/TEMPLATES.md).
# `boink build` compiles Rows.boink to Rows.roc in a staged copy (.boink/), then builds
# the app. On DVUI `window={win}` is a plain keyed each that the host culls.
Model : Rows.Model

main = App.{ init!, view }

init! : Str, Ctx(Model) => Model
init! = |args, ctx| Rows.init!(args, ctx)

view : View(Model)
view = Rows.view
