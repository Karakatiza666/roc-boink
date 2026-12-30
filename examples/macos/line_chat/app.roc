app [Model, main] {
	core: "../../../packages/core/main.roc",
	macos: "../../../packages/macos/main.roc",
	pf: platform "../../../platforms/macos/main.roc",
}

import core.App
import core.Grant
import core.View
import core.Ctx
import core.Template
import LineChat

# A line chat over TCP (design 0010) on the macOS platform. `boink build` compiles
# LineChat.boink to LineChat.roc in a staged copy (.boink/), then builds the app. The grants
# name the two ports the app may connect to: 8971 has a server in a spec, 8972 has none.

Model : LineChat.Model

main = App.{
	init!,
	view,
	ops,
	grants: [Grant.tcp({ endpoints: [Exact("127.0.0.1", 8971), Exact("127.0.0.1", 8972)] })],
}

init! : Str, Ctx(Model) => Model
init! = |args, ctx| LineChat.init!(args, ctx)

view : View(Model)
view = LineChat.view

# The view as template ops: the macOS platform takes them (decision D7).
ops : (Template.Block -> Ctx(Model)), (Template.Block, View(Model) => {}) -> Template(Model)
ops = LineChat.ops
