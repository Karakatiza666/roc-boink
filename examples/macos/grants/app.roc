app [Model, main] {
	core: "../../../packages/core/main.roc",
	macos: "../../../packages/macos/main.roc",
	pf: platform "../../../platforms/macos/main.roc",
}

import core.App
import core.View
import core.Ctx
import core.Grant
import core.Template
import Grants

# Grants.boink with the grants it needs.
Model : Grants.Model

main = App.{
	init!,
	view,
	ops,
	grants: [
		Grant.http({ origins: ["https://api.example.com"] }),
		Grant.files,
	],
}

init! : Str, Ctx(Model) => Model
init! = |args, ctx| Grants.init!(args, ctx)

view : View(Model)
view = Grants.view

# The view as template ops: the macOS platform takes them (decision D7).
ops : (Template.Block -> Ctx(Model)), (Template.Block, View(Model) => {}) -> Template(Model)
ops = Grants.ops
