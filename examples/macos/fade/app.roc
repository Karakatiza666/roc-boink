app [Model, main] {
	core: "../../../packages/core/main.roc",
	macos: "../../../packages/macos/main.roc",
	pf: platform "../../../platforms/macos/main.roc",
}

import core.App
import core.View
import core.Ctx
import core.Template
import Fade

# A fade-in and a fade-out as a .boink template on the macOS platform (the twin of
# examples/dvui_tpl/fade). `boink build` compiles Fade.boink to Fade.roc in a staged copy
# (.boink/), then builds the app. `in:` and `out:` lower to `macos.MacAnim` calls, static
# attributes that the host plays.
Model : Fade.Model

main = App.{ init!, view, ops }

init! : Str, Ctx(Model) => Model
init! = |args, ctx| Fade.init!(args, ctx)

view : View(Model)
view = Fade.view

# The view as template ops: the macOS platform takes them (decision D7).
ops : (Template.Block -> Ctx(Model)), (Template.Block, View(Model) => {}) -> Template(Model)
ops = Fade.ops
