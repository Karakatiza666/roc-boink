app [Model, main] {
	core: "../../../packages/core/main.roc",
	macos: "../../../packages/macos/main.roc",
	pf: platform "../../../platforms/macos/main.roc",
}

import core.App
import core.View
import core.Ctx
import core.Template
import Announce

# Announcements to VoiceOver as a .boink template on the macOS platform: `<text aria-live>` and
# `Os.announce!`. `boink build` compiles Announce.boink to Announce.roc in a staged copy
# (.boink/), then builds the app.
Model : Announce.Model

main = App.{ init!, view, ops }

init! : Str, Ctx(Model) => Model
init! = |args, ctx| Announce.init!(args, ctx)

view : View(Model)
view = Announce.view

# The view as template ops: the macOS platform takes them (decision D7).
ops : (Template.Block -> Ctx(Model)), (Template.Block, View(Model) => {}) -> Template(Model)
ops = Announce.ops
