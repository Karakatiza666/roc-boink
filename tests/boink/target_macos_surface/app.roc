app [Model, init!, ops, view] {
	core: "../../../packages/core/main.roc",
	macos: "../../../packages/macos/main.roc",
	pf: platform "../../../platforms/macos/main.roc",
}

import core.View
import core.Ctx
import core.Template
import Surface

# M19: Surface.roc is boink's module of Surface.boink for the macOS target (run.sh gives
# `--target=macos`); the app checks on the macOS platform.
Model : Surface.Model

init! : Str, Ctx(Model) => Model
init! = |_args, _ctx| { level: 0, resets: 0, fit: Bool.False, heard: "" }

view : View(Model)
view = Surface.view

ops : (U32 -> Ctx(Model)), (U32, View(Model) => {}) -> Template(Model)
ops = Surface.ops
