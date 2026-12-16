app [Model, main] {
	core: "../../../packages/core/main.roc",
	macos: "../../../packages/macos/main.roc",
	pf: platform "../../../platforms/macos/main.roc",
}

import core.App
import core.View
import core.Ctx
import core.Template
import Nav

# The router on the macOS platform (RT6): `Router` and the port `boink.nav`. `boink build`
# compiles Nav.boink to Nav.roc in a staged copy (.boink/), then builds the app.
Model : Nav.Model

main = App.{ init!, view, ops }

init! : Str, Ctx(Model) => Model
init! = |args, ctx| Nav.init!(args, ctx)

view : View(Model)
view = Nav.view

# The view as template ops: the macOS platform takes them (decision D7).
ops : (Template.Block -> Ctx(Model)), (Template.Block, View(Model) => {}) -> Template(Model)
ops = Nav.ops
