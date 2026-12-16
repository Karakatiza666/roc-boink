app [Model, main] {
	core: "../../../packages/core/main.roc",
	macos: "../../../packages/macos/main.roc",
	pf: platform "../../../platforms/macos/main.roc",
}

import core.App
import core.View
import core.Ctx
import core.Template
import FadeRows

# A windowed table whose rows fade in and out (MA1, docs/ANIMATION_DESIGN.md 4.7). The twin of
# fade_tpl for the rows of a `list`: the table fades a row that a model write inserts or removes
# (`insertRows`, `removeRows` with `.effectFade`), and a row that a scroll or an edge crossing
# mounts or unmounts does not fade. Its spec counts the animated row updates.
Model : FadeRows.Model

main = App.{ init!, view, ops }

init! : Str, Ctx(Model) => Model
init! = |args, ctx| FadeRows.init!(args, ctx)

view : View(Model)
view = FadeRows.view

# The view as template ops: the macOS platform takes them (decision D7).
ops : (Template.Block -> Ctx(Model)), (Template.Block, View(Model) => {}) -> Template(Model)
ops = FadeRows.ops
