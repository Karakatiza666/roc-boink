app [Model, main] {
	core: "../../../packages/core/main.roc",
	macos: "../../../packages/macos/main.roc",
	pf: platform "../../../platforms/macos/main.roc",
}

import core.App
import core.View
import core.Ctx
import core.Template
import Search

# `{#await}` on the macOS platform (step M10, AW6 step 6.5b): the twin of the web
# examples/search_tpl. `boink build` compiles Search.boink to Search.roc in a staged copy
# (.boink/), then builds the app. Run with tests/macos/search.steps (zig build
# macos-linux-test) and specs/search.scm.
Model : Search.Model

main = App.{ init!, view, ops }

init! : Str, Ctx(Model) => Model
init! = |args, ctx| Search.init!(args, ctx)

view : View(Model)
view = Search.view

# The view as template ops: the macOS platform takes them (decision D7), with the settle
# of an await part.
ops : (Template.Block -> Ctx(Model)), (Template.Block, View(Model) => {}) -> Template(Model)
ops = Search.ops
