app [Model, main] {
	core: "../../../packages/core/main.roc",
	macos: "../../../packages/macos/main.roc",
	pf: platform "../../../platforms/macos/main.roc",
}

import core.App
import core.View
import core.Ctx
import core.Template
import HttpFetch

# HttpFetch on the Zig scheduler (step M12) as a .boink template on the macOS platform. `boink
# build` compiles HttpFetch.boink to HttpFetch.roc in a staged copy (.boink/), then builds the app.
Model : HttpFetch.Model

main = App.{ init!, view, ops }

init! : Str, Ctx(Model) => Model
init! = |args, ctx| HttpFetch.init!(args, ctx)

view : View(Model)
view = HttpFetch.view

# The view as template ops: the macOS platform takes them (decision D7).
ops : (Template.Block -> Ctx(Model)), (Template.Block, View(Model) => {}) -> Template(Model)
ops = HttpFetch.ops
