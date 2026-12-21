app [Model, main] {
	core: "../../../packages/core/main.roc",
	macos: "../../../packages/macos/main.roc",
	pf: platform "../../../platforms/macos/main.roc",
}

import core.App
import core.View
import core.Ctx
import core.Template
import Users

# `{#each}` over a `Dict` on the macOS platform (IT3, docs/TEMPLATES_DESIGN.md 5.12a): an insert,
# an update of one key and a remove. `boink build` compiles Users.boink to Users.roc in a staged
# copy (.boink/), then builds the app. Run with tests/macos/dict.steps (zig build
# macos-linux-test).
Model : Users.Model

main = App.{ init!, view, ops }

init! : Str, Ctx(Model) => Model
init! = |args, ctx| Users.init!(args, ctx)

view : View(Model)
view = Users.view

# The view as template ops: the macOS platform takes them (decision D7).
ops : (Template.Block -> Ctx(Model)), (Template.Block, View(Model) => {}) -> Template(Model)
ops = Users.ops
