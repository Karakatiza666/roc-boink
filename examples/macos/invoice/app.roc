app [Model, main] {
	core: "../../../packages/core/main.roc",
	macos: "../../../packages/macos/main.roc",
	pf: platform "../../../platforms/macos/main.roc",
}

import core.App
import core.View
import core.Ctx
import core.Template
import core.Grant
import Invoice

# Print and PDF (core Print) as a .boink template on the macOS platform. `boink build`
# compiles Invoice.boink to Invoice.roc in a staged copy (.boink/), then builds the app.
Model : Invoice.Model

main = App.{ init!, view, ops, grants: [Grant.print] }

init! : Str, Ctx(Model) => Model
init! = |args, ctx| Invoice.init!(args, ctx)

view : View(Model)
view = Invoice.view

# The view as template ops: the macOS platform takes them (decision D7).
ops : (Template.Block -> Ctx(Model)), (Template.Block, View(Model) => {}) -> Template(Model)
ops = Invoice.ops
