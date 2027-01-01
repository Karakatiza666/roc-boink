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

# Grants.boink with every grant but Grant.files, so the file button stops the app. With
# app.roc it holds every grant mark, which scripts/spec-macos.sh looks for in the two archives.
Model : Grants.Model

main = App.{
	init!,
	view,
	ops,
	grants: [
		Grant.http({ origins: ["https://api.example.com"] }),
		Grant.paths,
		Grant.clipboard,
		Grant.notifications,
		Grant.open_urls({ schemes: ["https"] }),
		Grant.open_files,
		Grant.processes({ programs: ["/usr/bin/true"] }),
		Grant.tcp({ endpoints: [AnyEndpoint] }),
		Grant.sqlite,
		Grant.env({ names: ["HOME"] }),
		Grant.print,
		Grant.microphone,
		Grant.camera,
		Grant.js,
	],
}

init! : Str, Ctx(Model) => Model
init! = |args, ctx| Grants.init!(args, ctx)

view : View(Model)
view = Grants.view

# The view as template ops: the macOS platform takes them (decision D7).
ops : (Template.Block -> Ctx(Model)), (Template.Block, View(Model) => {}) -> Template(Model)
ops = Grants.ops
