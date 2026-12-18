app [Model, main] {
	core: "../../../packages/core/main.roc",
	macos: "../../../packages/macos/main.roc",
	pf: platform "../../../platforms/macos/main.roc",
	valid: "../../../packages/valid/main.roc",
}

import core.App
import core.View
import core.Ctx
import core.Template
import Signup

# A form on the macOS platform (FM6): `Form` with a `valid` schema, as the web's form. `boink build`
# compiles Signup.boink to Signup.roc in a staged copy (.boink/), then builds the app.
Model : Signup.Model

main = App.{ init!, view, ops }

init! : Str, Ctx(Model) => Model
init! = |args, ctx| Signup.init!(args, ctx)

view : View(Model)
view = Signup.view

# The view as template ops: the macOS platform takes them (decision D7).
ops : (Template.Block -> Ctx(Model)), (Template.Block, View(Model) => {}) -> Template(Model)
ops = Signup.ops
