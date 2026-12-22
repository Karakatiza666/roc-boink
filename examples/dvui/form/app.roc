app [Model, main] {
	core: "../../../packages/core/main.roc",
	dvui: "../../../packages/dvui/main.roc",
	pf: platform "../../../platforms/dvui/main.roc",
	valid: "../../../packages/valid/main.roc",
}

import core.App
import core.View
import core.Ctx
import core.Template
import Signup

# A form on the DVUI platform: `Form` with a `valid` schema, as the web's and the macOS form.
# `boink build` compiles Signup.boink to Signup.roc in a staged copy (.boink/), then builds the app.
Model : Signup.Model

main = App.{ init!, view, ops }

init! : Str, Ctx(Model) => Model
init! = |args, ctx| Signup.init!(args, ctx)

view : View(Model)
view = Signup.view

ops : (Template.Block -> Ctx(Model)), (Template.Block, View(Model) => {}) -> Template(Model)
ops = Signup.ops
