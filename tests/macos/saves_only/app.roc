app [Model, main] {
	core: "../../../packages/core/main.roc",
	macos: "../../../packages/macos/main.roc",
	pf: platform "../../../platforms/macos/main.roc",
}

import core.App
import core.View
import core.Ctx
import core.Template
import Saver

# An app that uses core Saves and no other part of libboink_media, for tests/macos/saves_only.steps
# (scripts/macos.sh media): it gets no library for packs or sound.
Model : Saver.Model

main = App.{ init!, view, ops }

init! : Str, Ctx(Model) => Model
init! = |args, ctx| Saver.init!(args, ctx)

view : View(Model)
view = Saver.view

ops : (Template.Block -> Ctx(Model)), (Template.Block, View(Model) => {}) -> Template(Model)
ops = Saver.ops
