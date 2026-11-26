app [Model, init!, view] {
	core: "../../../packages/core/main.roc",
	macos: "../../../packages/macos/main.roc",
	pf: platform "../../../platforms/web/main.roc",
}

import core.View
import core.Ctx
import Gallery

# T11: Gallery.roc is boink's module of Gallery.boink for the macOS target (run.sh gives
# `--target=macos`: the macOS platform is step T12, so this app checks on the web platform,
# whose `Model`, `init!` and `view` are the same).
Model : Gallery.Model

init! : Str, Ctx(Model) => Model
init! = |_args, _ctx| { name: "", note: "", on: Bool.True, level: 50, pick: "Low", items: [], wide: Bool.False, over: Bool.False, heard: "" }

view : View(Model)
view = Gallery.view
