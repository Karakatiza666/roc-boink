app [Model, main] {
	core: "../../../packages/core/main.roc",
	macos: "../../../packages/macos/main.roc",
	pf: platform "../../../platforms/macos/main.roc",
}

import core.App
import core.View
import core.Ctx
import core.Template
import Gallery

# T11: Gallery.roc is boink's module of Gallery.boink for the macOS target (run.sh gives
# `--target=macos`). T12: the app checks on the macOS platform, which takes the op list.
Model : Gallery.Model

main = App.{ init!, view, ops }

init! : Str, Ctx(Model) => Model
init! = |_args, _ctx| { name: "", note: "", on: Bool.True, level: 50, pick: "Low", items: [], wide: Bool.False, over: Bool.False, heard: "", pos: 0.0, taps: 0, samples: 0, locked: Bool.False }

view : View(Model)
view = Gallery.view

ops : (Template.Block -> Ctx(Model)), (Template.Block, View(Model) => {}) -> Template(Model)
ops = Gallery.ops
